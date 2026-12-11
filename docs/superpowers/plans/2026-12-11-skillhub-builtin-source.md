# SkillHub Built-in Source Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add iFlytek's hosted SkillHub (`https://skill.xfyun.cn`) as a built-in, default-enabled, user-disableable skill registry source with anonymous search, archive install, and version-aware upgrades.

**Architecture:** Sources return origin-neutral `RegistrySkillEntry` values carrying either a `GitDirSpec` or a `PackageSpec`. Package installs resolve a signed download URL, fetch/extract a bounded, zip-slip-safe archive, then install through the existing `SkillInstallService` manifest path with a persisted `SkillOrigin`. Upgrades compare `pub_semver` versions from the source's install plan.

**Tech Stack:** Flutter/Dart, `http`, `archive` 4.0.9, `crypto`, `pub_semver` 2.2.0 (all already in `client/pubspec.yaml`), existing `SkillAcquisitionEngine` instruction AST, slang l10n.

## Global Constraints

- **Never run `flutter test`.** Run tests with `cd client && dart run tool/run_tests.dart <paths>`.
- Inner loop is `cd client && flutter analyze`; run the full suite (`cd client && dart run tool/run_tests.dart`, background) once before delivery.
- l10n: generic skill strings go in `client/lib/i18n/skills_en.i18n.json` and `skills_zh.i18n.json`; regenerate with `cd client && dart run tool/generate_l10n.dart` (never build_runner).
- Storage: never use `Directory.current`; all file access goes through injected `HomeStorage.fs` / `Filesystem` and `AppPaths` helpers. Package installs reuse `SkillInstallService._installFiles`, which already writes through `manifest.remoteFileStore()` when remote.
- Diagnostics use `appLogger` from `../../utils/logging/logger.dart`; no `print`. User-visible copy goes through l10n.
- Package download: HTTPS only; zip ≤ 20 MB, extracted ≤ 100 MB, ≤ 2000 entries, single file ≤ 20 MB; reject absolute paths, `..`, and symlinks.
- Do not touch unrelated working-tree files (`.teampilot/launch.json`, `client/third_party/fastforge`, `docs/superpowers/plans/2026-12-11-git-index-staging.md`).
- Commit after each task with the message shown in that task.

---

## File Structure

**Create**
- `client/lib/models/registry_skill_entry.dart` — `RegistrySkillEntry`, sealed `SkillInstallSpec` (`GitDirSpec`, `PackageSpec`).
- `client/lib/services/skill/package/skill_package_archive.dart` — `SkillPackageErrorCode`, `SkillPackageException`, bounded zip fetch/extract.
- `client/lib/services/skill/package/skill_package_resolver.dart` — `SkillPackageInstallPlan`, `SkillPackageResolver`, `SkillPackageResolverLookup`.
- `client/lib/services/skill/registry/skillhub_registry_source.dart` — SkillHub search + install-plan resolution.
- `client/lib/pages/skills/skill_error_text.dart` — maps cubit error sentinels to localized text.
- `client/lib/pages/skills/registry_skill_card.dart` — card for origin-neutral entries (replaces `marketplace_skill_card.dart`).
- Tests: `client/test/models/skill_registry_source_test.dart`, `client/test/models/skill_origin_test.dart`, `client/test/models/registry_skill_entry_test.dart`, `client/test/models/skill_pack_instruction_package_test.dart`, `client/test/services/skill/package/skill_package_archive_test.dart`, `client/test/services/skill/registry/skillhub_registry_source_test.dart`, `client/test/services/skill/registry/skill_registry_factory_test.dart`, `client/test/services/skill/skill_package_install_test.dart`.

**Modify**
- `client/lib/models/skill_registry_source.dart` — `skillhub` protocol, default source, serialization/merge.
- `client/packages/teampilot-agent-api/lib/src/models/skill.dart` — `SkillOrigin`, `Skill.origin`/`effectiveOrigin`/`source`, `SkillUpdateInfo` version fields.
- `client/packages/teampilot-agent-api/lib/src/models/skill_pack_instruction.dart` — `PackageInstruction` + parser.
- `client/lib/services/skill/registry/skill_registry_source.dart` — page entries become `RegistrySkillEntry`.
- `client/lib/services/skill/registry/api_registry_source.dart`, `git_repo_registry_source.dart` — emit `RegistrySkillEntry`.
- `client/lib/services/skill/registry/skill_registry_factory.dart` — SkillHub branch + resolver lookup.
- `client/lib/services/skill/skill_install_service.dart` — origin persistence, package install/check/update.
- `client/lib/services/skill/skill_acquisition_engine.dart` — `PackageInstruction` dispatch + injected package installer + public `installPackage`.
- `client/lib/cubits/skill_cubit.dart` — entry model, install dispatch, package error sentinels.
- `client/lib/models/unified_skill_entry.dart` — wrap `RegistrySkillEntry` (field name stays `skill`).
- `client/lib/pages/skills/skill_discovery_helpers.dart`, `skill_discovery_section.dart`, `skill_installed_section.dart`, `skill_registries_section.dart`, `skill_management_page.dart` — new entry model, built-in ids, token field, error mapping.
- `client/lib/services/catalog/catalog_production.dart` — hit mapping from `RegistrySkillEntry`.
- `client/lib/services/skill/marketplace/skill_marketplace_source.dart` — remove `MarketplaceSkill`, add `MarketplaceAuthException`.
- `client/lib/app/bootstrap/catalog_wiring.dart` — resolver lookup + package installer wiring.
- Existing tests referencing `MarketplaceSkill` or `DiscoverableSkill` constructors.

---

### Task 1: Registry protocol and default SkillHub source

**Files:**
- Modify: `client/lib/models/skill_registry_source.dart`
- Test: `client/test/models/skill_registry_source_test.dart` (create)

**Interfaces:**
- Consumes: nothing.
- Produces: `SkillRegistryProtocol.skillhub`; `SkillRegistrySourceConfig.defaultBaseUrl(SkillRegistryProtocol.skillhub) == 'https://skill.xfyun.cn'`; `SkillRegistriesConfig.defaults()` contains `id: 'skillHub'` with `enabled: true`; `SkillRegistriesConfig.builtInSourceIds`.

- [ ] **Step 1: Write the failing test**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/skill_registry_source.dart';

void main() {
  test('defaults include an enabled SkillHub source', () {
    final cfg = SkillRegistriesConfig.defaults();
    final hub = cfg.byId('skillHub')!;
    expect(hub.kind, SkillRegistryKind.api);
    expect(hub.protocol, SkillRegistryProtocol.skillhub);
    expect(hub.enabled, isTrue);
    expect(hub.baseUrl, 'https://skill.xfyun.cn');
  });

  test('skillhub protocol round-trips through JSON', () {
    const source = SkillRegistrySourceConfig(
      id: 'skillHub',
      kind: SkillRegistryKind.api,
      label: 'SkillHub',
      protocol: SkillRegistryProtocol.skillhub,
      baseUrl: 'https://skill.example.com',
      enabled: false,
      apiToken: 't',
    );
    final back = SkillRegistriesConfig.fromJson(
      SkillRegistriesConfig(sources: const [source]).toJson(),
    );
    final hub = back.byId('skillHub')!;
    expect(hub.protocol, SkillRegistryProtocol.skillhub);
    expect(hub.enabled, isFalse);
    expect(hub.baseUrl, 'https://skill.example.com');
    expect(hub.apiToken, 't');
  });

  test('legacy config without skillHub gains the default source', () {
    final back = SkillRegistriesConfig.fromJson({
      'sources': [
        {
          'id': 'skillsSh',
          'kind': 'api',
          'label': 'skills.sh',
          'protocol': 'skillsSh',
        },
      ],
    });
    expect(back.sources.where((s) => s.id == 'skillHub').length, 1);
    expect(back.byId('skillHub')!.enabled, isTrue);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/models/skill_registry_source_test.dart`
Expected: FAIL — `SkillRegistryProtocol.skillhub` is not defined.

- [ ] **Step 3: Write the implementation**

In `client/lib/models/skill_registry_source.dart`:

```dart
enum SkillRegistryProtocol { skillsSh, skillsMp, skillhub }
```

```dart
  static String defaultBaseUrl(SkillRegistryProtocol protocol) =>
      switch (protocol) {
        SkillRegistryProtocol.skillsSh => 'https://skills.sh',
        SkillRegistryProtocol.skillsMp => 'https://skillsmp.com/api/v1',
        SkillRegistryProtocol.skillhub => 'https://skill.xfyun.cn',
      };
```

In `toJson`, the existing `if (kind == SkillRegistryKind.api) 'protocol': ...` becomes:

```dart
      'protocol': switch (protocol) {
        SkillRegistryProtocol.skillsMp => 'skillsMp',
        SkillRegistryProtocol.skillhub => 'skillhub',
        _ => 'skillsSh',
      },
```

In `fromJson`, replace the protocol parsing with:

```dart
    final protocolRaw = (json['protocol'] as String?)?.trim().toLowerCase();
    final protocol = switch (protocolRaw) {
      'skillsmp' => SkillRegistryProtocol.skillsMp,
      'skillhub' => SkillRegistryProtocol.skillhub,
      _ => SkillRegistryProtocol.skillsSh,
    };
```

In `defaults()`, add after the `skillsMp` source:

```dart
      SkillRegistrySourceConfig(
        id: 'skillHub',
        kind: SkillRegistryKind.api,
        label: 'SkillHub',
        protocol: SkillRegistryProtocol.skillhub,
        baseUrl: SkillRegistrySourceConfig.defaultBaseUrl(
          SkillRegistryProtocol.skillhub,
        ),
      ),
```

Add the built-in id set next to `defaults()` and rewrite the merge in `fromJson`:

```dart
  static const builtInSourceIds = {'skillsSh', 'skillsMp', 'skillHub'};
```

```dart
    final merged = <SkillRegistrySourceConfig>[
      for (final id in const ['skillsSh', 'skillsMp', 'skillHub'])
        byId[id] ?? d.byId(id)!,
      for (final s in parsed)
        if (!builtInSourceIds.contains(s.id)) s,
    ];
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/models/skill_registry_source_test.dart`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add client/lib/models/skill_registry_source.dart client/test/models/skill_registry_source_test.dart
git commit -m "feat(skills): add skillhub registry protocol and default source"
```

---

### Task 2: `SkillOrigin` on the installed skill model

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/models/skill.dart`
- Modify: `client/lib/services/skill/skill_install_service.dart`
- Modify: `client/lib/services/skill/skill_acquisition_engine.dart`
- Modify: `client/lib/cubits/skill_cubit.dart`, `client/lib/app/bootstrap/catalog_wiring.dart`, `client/test/cubits/skill_cubit_test.dart` (registrar closures)
- Test: `client/test/models/skill_origin_test.dart` (create)

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `enum SkillOriginKind { git, package }`
  - `class SkillOrigin` with `const SkillOrigin.git()`, `const SkillOrigin.package({required String registryId, required String slug, String? version})`, `toJson()`, `SkillOrigin.fromJson(Map<String, Object?>)`.
  - `Skill.origin` (`SkillOrigin?`), `Skill.effectiveOrigin` (infers git from repo fields), `Skill.source` returns `<registryId>/<slug>` for package origins.
  - `SkillInstallService.installLocal(..., SkillOrigin? origin, bool enabled, int? installedAt)`.
  - `SkillDirectoryRegistrar` accepts `SkillOrigin? origin` and `String? readmeUrl`.

- [ ] **Step 1: Write the failing test**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('package origin round-trips and drives source label', () {
    const origin = SkillOrigin.package(
      registryId: 'skillHub',
      slug: 'pdf',
      version: '1.2.0',
    );
    final skill = Skill(
      id: 'skillHub:pdf',
      name: 'PDF',
      description: '',
      directory: 'skillHub-pdf',
      origin: origin,
      installedAt: 1,
      updatedAt: 2,
    );
    final back = Skill.fromJson(skill.toJson());
    expect(back.origin?.kind, SkillOriginKind.package);
    expect(back.origin?.registryId, 'skillHub');
    expect(back.origin?.slug, 'pdf');
    expect(back.origin?.version, '1.2.0');
    expect(back.source, 'skillHub/pdf');
  });

  test('legacy skill without origin infers git, else local', () {
    final git = Skill.fromJson({
      'id': 'o/r:dir',
      'name': 'n',
      'directory': 'dir',
      'repoOwner': 'o',
      'repoName': 'r',
      'repoBranch': 'main',
      'installedAt': 1,
      'updatedAt': 1,
    });
    expect(git.effectiveOrigin?.kind, SkillOriginKind.git);
    expect(git.source, 'o/r');

    final local = Skill.fromJson({
      'id': 'local:x',
      'name': 'x',
      'directory': 'x',
      'installedAt': 1,
      'updatedAt': 1,
    });
    expect(local.effectiveOrigin, isNull);
    expect(local.source, 'local');
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/models/skill_origin_test.dart`
Expected: FAIL — `SkillOrigin` / `origin` not defined.

- [ ] **Step 3: Write the implementation**

In `client/packages/teampilot-agent-api/lib/src/models/skill.dart`, before `class Skill`:

```dart
enum SkillOriginKind { git, package }

class SkillOrigin {
  const SkillOrigin._({
    required this.kind,
    this.registryId,
    this.slug,
    this.version,
  });

  const SkillOrigin.git() : this._(kind: SkillOriginKind.git);

  const SkillOrigin.package({
    required String registryId,
    required String slug,
    String? version,
  }) : this._(
         kind: SkillOriginKind.package,
         registryId: registryId,
         slug: slug,
         version: version,
       );

  final SkillOriginKind kind;
  final String? registryId;
  final String? slug;
  final String? version;

  Map<String, Object?> toJson() => switch (kind) {
    SkillOriginKind.git => {'kind': 'git'},
    SkillOriginKind.package => {
      'kind': 'package',
      'registryId': registryId,
      'slug': slug,
      if (version != null && version!.isNotEmpty) 'version': version,
    },
  };

  factory SkillOrigin.fromJson(Map<String, Object?> json) {
    if ((json['kind'] as String?) == 'package') {
      return SkillOrigin.package(
        registryId: json['registryId'] as String? ?? '',
        slug: json['slug'] as String? ?? '',
        version: json['version'] as String?,
      );
    }
    return const SkillOrigin.git();
  }

  @override
  bool operator ==(Object other) =>
      other is SkillOrigin &&
      kind == other.kind &&
      registryId == other.registryId &&
      slug == other.slug &&
      version == other.version;

  @override
  int get hashCode => Object.hash(kind, registryId, slug, version);
}
```

In `Skill`: add constructor parameter `this.origin`, field `final SkillOrigin? origin;`, and getters:

```dart
  SkillOrigin? get effectiveOrigin =>
      origin ?? (repoOwner != null ? const SkillOrigin.git() : null);

  String get source {
    final o = effectiveOrigin;
    if (o?.kind == SkillOriginKind.package) {
      return '${o!.registryId}/${o.slug}';
    }
    return repoOwner != null ? '$repoOwner/$repoName' : 'local';
  }
```

In `copyWith` add `SkillOrigin? origin, bool clearOrigin = false,` and pass `origin: clearOrigin ? null : (origin ?? this.origin),`. In `toJson` add `if (origin != null) 'origin': origin!.toJson(),`. In `fromJson`:

```dart
  factory Skill.fromJson(Map<String, Object?> json) {
    final originRaw = json['origin'];
    return Skill(
      id: json['id'] as String,
      name: json['name'] as String,
      description: json['description'] as String? ?? '',
      directory: json['directory'] as String,
      repoOwner: json['repoOwner'] as String?,
      repoName: json['repoName'] as String?,
      repoBranch: json['repoBranch'] as String?,
      readmeUrl: json['readmeUrl'] as String?,
      enabled: json['enabled'] as bool? ?? true,
      installedAt: json['installedAt'] as int,
      contentHash: json['contentHash'] as String?,
      updatedAt: json['updatedAt'] as int,
      origin: originRaw is Map
          ? SkillOrigin.fromJson(originRaw.cast<String, Object?>())
          : null,
    );
  }
```

In `SkillUpdateInfo` (same file, line ~191) add the version fields:

```dart
  const SkillUpdateInfo({
    required this.id,
    required this.name,
    required this.remoteHash,
    this.currentHash,
    this.currentVersion,
    this.remoteVersion,
  });

  final String? currentVersion;
  final String? remoteVersion;
```

```dart
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'currentHash': currentHash,
    'remoteHash': remoteHash,
    if (currentVersion != null) 'currentVersion': currentVersion,
    if (remoteVersion != null) 'remoteVersion': remoteVersion,
  };
```

```dart
  factory SkillUpdateInfo.fromJson(Map<String, Object?> json) =>
      SkillUpdateInfo(
        id: json['id'] as String,
        name: json['name'] as String,
        currentHash: json['currentHash'] as String?,
        remoteHash: json['remoteHash'] as String,
        currentVersion: json['currentVersion'] as String?,
        remoteVersion: json['remoteVersion'] as String?,
      );
```

In `client/lib/services/skill/skill_install_service.dart`, `installLocal` (line ~104) gains these parameters after `String? idOverride`:

```dart
    SkillOrigin? origin,
    bool enabled = true,
    int? installedAt,
```

and its `Skill(...)` becomes:

```dart
    final skill = Skill(
      id: id,
      name: name,
      description: description,
      directory: basename,
      repoOwner: repoOwner,
      repoName: repoName,
      repoBranch: repoBranch,
      readmeUrl: readmeUrl,
      origin: origin,
      enabled: enabled,
      installedAt: installedAt ?? now,
      contentHash: hash,
      updatedAt: now,
    );
```

`registerInstalledDirectory` (line ~383) gains `SkillOrigin? origin, String? readmeUrl,` and its `Skill(...)` gains:

```dart
      readmeUrl: readmeUrl,
      origin: origin,
```

In `client/lib/services/skill/skill_acquisition_engine.dart`:

```dart
typedef SkillDirectoryRegistrar =
    Future<Skill> Function({
      required String id,
      required String directory,
      SkillOrigin? origin,
      String? readmeUrl,
    });
```

Update the three closures (verified: only three sites exist):

`client/lib/cubits/skill_cubit.dart` (default engine, line ~195):

```dart
             registerDirectory:
                 ({
                   required String id,
                   required String directory,
                   SkillOrigin? origin,
                   String? readmeUrl,
                 }) => _repo.install.registerInstalledDirectory(
                   id: id,
                   directory: directory,
                   origin: origin,
                   readmeUrl: readmeUrl,
                 ),
```

`client/lib/app/bootstrap/catalog_wiring.dart` (line ~70):

```dart
    registerDirectory:
        ({
          required String id,
          required String directory,
          SkillOrigin? origin,
          String? readmeUrl,
        }) => skillInstallService.registerInstalledDirectory(
          id: id,
          directory: directory,
          origin: origin,
          readmeUrl: readmeUrl,
        ),
```

`client/test/cubits/skill_cubit_test.dart` (line ~87): give the closure the same two optional named parameters and forward them.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/models/skill_origin_test.dart test/services/skill/skill_install_service_test.dart test/cubits/skill_cubit_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/packages/teampilot-agent-api/lib/src/models/skill.dart client/lib/services/skill/skill_install_service.dart client/lib/services/skill/skill_acquisition_engine.dart client/lib/cubits/skill_cubit.dart client/lib/app/bootstrap/catalog_wiring.dart client/test/models/skill_origin_test.dart client/test/cubits/skill_cubit_test.dart
git commit -m "feat(skills): persist skill origin for git and package installs"
```

---

### Task 3: Origin-neutral registry entries

**Files:**
- Create: `client/lib/models/registry_skill_entry.dart`
- Modify: `client/lib/models/unified_skill_entry.dart`
- Modify: `client/lib/services/skill/registry/skill_registry_source.dart`
- Modify: `client/lib/services/skill/registry/api_registry_source.dart`
- Modify: `client/lib/services/skill/registry/git_repo_registry_source.dart`
- Modify: `client/lib/services/skill/marketplace/skill_marketplace_source.dart` (remove `MarketplaceSkill`)
- Modify: `client/lib/cubits/skill_cubit.dart` (entry type + `_UnifiedSkillCatalogEntry.skill` + `installUnifiedEntry`)
- Modify: `client/lib/services/catalog/catalog_production.dart`
- Modify: `client/lib/pages/skills/skill_discovery_helpers.dart`
- Rename/replace: `client/lib/pages/skills/marketplace_skill_card.dart` → `client/lib/pages/skills/registry_skill_card.dart`
- Modify: `client/lib/pages/skills/skill_discovery_section.dart`
- Modify existing tests (9 sites): `client/test/services/skill/registry/api_registry_source_test.dart`, `git_repo_registry_source_test.dart`, `skill_registry_source_test.dart`, `client/test/services/skill/marketplace/skill_marketplace_source_test.dart`, `client/test/services/skill/skill_catalog_metrics_mapping_test.dart`, `client/test/cubits/skill_unified_discovery_test.dart`, `client/test/cubits/skill_cubit_test.dart`, `client/test/pages/skills/skill_discovery_section_test.dart`
- Test: `client/test/models/registry_skill_entry_test.dart` (create)

**Interfaces:**
- Consumes: `Skill` / `SkillOrigin` from Task 2.
- Produces:
  - `sealed class SkillInstallSpec` with `GitDirSpec({owner, repo, branch = 'main', directory, readmeUrl})` (`isDirect`, `githubUrl`) and `PackageSpec({registryId, slug, version})` (`entryKey`).
  - `RegistrySkillEntry({key, name, description, sourceLabel, install, detailUrl, metrics})` with `isInstalledDirectly` and `detailsUrl`.
  - `SkillRegistryPage.entries` is `List<RegistrySkillEntry>`.
  - `UnifiedSkillEntry.skill` is a `RegistrySkillEntry`; `dedupeKey => skill.key.toLowerCase()`.

- [ ] **Step 1: Write the failing test**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/registry_skill_entry.dart';
import 'package:teampilot/models/unified_skill_entry.dart';

void main() {
  test('git dir spec flags direct installs', () {
    const direct = GitDirSpec(owner: 'o', repo: 'r', directory: 'skills/x');
    const repoOnly = GitDirSpec(owner: 'o', repo: 'r');
    expect(direct.isDirect, isTrue);
    expect(direct.githubUrl, 'https://github.com/o/r');
    expect(repoOnly.isDirect, isFalse);
  });

  test('package spec key namespaces by registry id', () {
    const a = PackageSpec(registryId: 'skillHub', slug: 'pdf');
    const b = PackageSpec(registryId: 'customHub', slug: 'pdf');
    expect(a.entryKey, 'skillHub:pdf');
    expect(a.entryKey, isNot(b.entryKey));
  });

  test('unified entry dedupe key uses entry key', () {
    const entry = RegistrySkillEntry(
      key: 'o/r/dir',
      name: 'n',
      description: 'd',
      sourceLabel: 'repo',
      install: GitDirSpec(owner: 'o', repo: 'r', directory: 'dir'),
    );
    const unified = UnifiedSkillEntry(skill: entry, sourceId: 'git');
    expect(unified.dedupeKey, 'o/r/dir');
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/models/registry_skill_entry_test.dart`
Expected: FAIL — `registry_skill_entry.dart` not found.

- [ ] **Step 3: Create the entry model**

Create `client/lib/models/registry_skill_entry.dart`:

```dart
import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

sealed class SkillInstallSpec {
  const SkillInstallSpec();
}

@immutable
final class GitDirSpec extends SkillInstallSpec {
  const GitDirSpec({
    required this.owner,
    required this.repo,
    this.branch = 'main',
    this.directory,
    this.readmeUrl,
  });

  final String owner;
  final String repo;
  final String branch;
  final String? directory;
  final String? readmeUrl;

  bool get isDirect => directory != null && directory!.trim().isNotEmpty;

  String get githubUrl => readmeUrl ?? 'https://github.com/$owner/$repo';

  @override
  bool operator ==(Object other) =>
      other is GitDirSpec &&
      owner == other.owner &&
      repo == other.repo &&
      branch == other.branch &&
      directory == other.directory &&
      readmeUrl == other.readmeUrl;

  @override
  int get hashCode => Object.hash(owner, repo, branch, directory, readmeUrl);
}

@immutable
final class PackageSpec extends SkillInstallSpec {
  const PackageSpec({
    required this.registryId,
    required this.slug,
    this.version,
  });

  final String registryId;
  final String slug;
  final String? version;

  String get entryKey => '$registryId:$slug';

  @override
  bool operator ==(Object other) =>
      other is PackageSpec &&
      registryId == other.registryId &&
      slug == other.slug &&
      version == other.version;

  @override
  int get hashCode => Object.hash(registryId, slug, version);
}

@immutable
class RegistrySkillEntry {
  const RegistrySkillEntry({
    required this.key,
    required this.name,
    required this.description,
    required this.sourceLabel,
    required this.install,
    this.detailUrl,
    this.metrics = const CatalogMetrics(),
  });

  final String key;
  final String name;
  final String description;
  final String sourceLabel;
  final String? detailUrl;
  final CatalogMetrics metrics;
  final SkillInstallSpec install;

  bool get isInstalledDirectly => switch (install) {
    PackageSpec() => true,
    GitDirSpec(:final isDirect) => isDirect,
  };

  String? get detailsUrl => switch (install) {
    GitDirSpec(:final githubUrl) => githubUrl,
    PackageSpec() => detailUrl,
  };
}
```

Replace `client/lib/models/unified_skill_entry.dart`:

```dart
import 'registry_skill_entry.dart';

class UnifiedSkillEntry {
  const UnifiedSkillEntry({
    required this.skill,
    required this.sourceId,
    this.repoKey,
  });

  final RegistrySkillEntry skill;
  final String sourceId;

  /// git 源过滤用（`owner__name`）。
  final String? repoKey;

  String get dedupeKey => skill.key.toLowerCase();
}
```

- [ ] **Step 4: Migrate sources and models**

`client/lib/services/skill/registry/skill_registry_source.dart`: import `../../../models/registry_skill_entry.dart` and change:

```dart
  final List<RegistrySkillEntry> entries;
```

`api_registry_source.dart`: import the entry model. The skills.sh mapping (line ~104) becomes:

```dart
            (e) => RegistrySkillEntry(
              key: e.key,
              name: e.name,
              description: '',
              sourceLabel: config.label,
              detailUrl:
                  e.readmeUrl ??
                  'https://github.com/${e.repoOwner}/${e.repoName}',
              metrics: e.metrics,
              install: GitDirSpec(
                owner: e.repoOwner,
                repo: e.repoName,
                branch: e.repoBranch,
                directory: e.directory,
                readmeUrl: e.readmeUrl,
              ),
            ),
```

The SkillsMP list (line ~170) becomes:

```dart
      final skills = <RegistrySkillEntry>[];
```

and each item (line ~178):

```dart
          RegistrySkillEntry(
            key: key,
            name: name,
            description: description,
            sourceLabel: config.label,
            detailUrl: githubUrl,
            metrics: CatalogMetrics(
              adoptionCount: installs,
              rating: rating,
              ratingCount: ratingCount,
              updatedAtMs: updatedAt == null ? null : updatedAt * 1000,
            ),
            install: GitDirSpec(owner: owner, repo: repo, readmeUrl: githubUrl),
          ),
```

(Keep the existing variable names/derivations in that block; only the class and `install` mapping change.)

`git_repo_registry_source.dart` `_toMarketplace` (line ~61) becomes:

```dart
  RegistrySkillEntry _toEntry(DiscoverableSkill d) => RegistrySkillEntry(
    key: d.key,
    name: d.name,
    description: d.description,
    sourceLabel: config.label,
    detailUrl: d.readmeUrl ?? 'https://github.com/${d.repoOwner}/${d.repoName}',
    metrics: d.metrics,
    install: GitDirSpec(
      owner: d.repoOwner,
      repo: d.repoName,
      branch: d.repoBranch.isEmpty ? 'main' : d.repoBranch,
      directory: d.directory,
      readmeUrl: d.readmeUrl,
    ),
  );
```

Rename its call site from `_toMarketplace(d)` to `_toEntry(d)`.

`skill_marketplace_source.dart`: delete `class MarketplaceSkill` (lines 5-65) and add after `MarketplaceQuotaException`:

```dart
class MarketplaceAuthException extends MarketplaceFetchException {
  MarketplaceAuthException(super.message);
}
```

- [ ] **Step 5: Update the cubit, catalog production, and helpers**

`client/lib/cubits/skill_cubit.dart`:

- In `_UnifiedSkillCatalogEntry` (line ~1107): `RegistrySkillEntry get skill => entry.skill;` (add the import).
- `_mergeEntries` needs no structural change (it already passes `skill: skill`), but `skill` is now a `RegistrySkillEntry`.
- Replace `installUnifiedEntry` with this interim version (package branch lands in Task 7):

```dart
  Future<void> installUnifiedEntry(UnifiedSkillEntry e) async {
    final skill = e.skill;
    if (state.busyIds.contains(skill.key)) return;
    emit(
      state.copyWith(busyIds: {...state.busyIds, skill.key}, clearError: true),
    );
    try {
      final spec = skill.install;
      if (spec is GitDirSpec && spec.isDirect) {
        await _acquisitionEngine.installGitDir(
          DiscoverableSkill(
            key: skill.key,
            name: skill.name,
            description: skill.description,
            directory: spec.directory!,
            readmeUrl: spec.readmeUrl ?? skill.detailUrl,
            repoOwner: spec.owner,
            repoName: spec.repo,
            repoBranch: spec.branch,
          ),
        );
        final installed = await _repo.loadInstalled();
        emit(state.copyWith(installed: installed));
      } else if (spec is GitDirSpec) {
        final added = await addRegistrySource(
          SkillRegistrySourceConfig(
            id: 'git-${spec.owner}-${spec.repo}',
            kind: SkillRegistryKind.gitRepo,
            label: '${spec.owner}/${spec.repo}',
            gitOwner: spec.owner,
            gitName: spec.repo,
            gitBranch: spec.branch,
          ),
        );
        if (added) {
          emit(state.copyWith(noticeMessage: marketplaceRepoAddedNoticeKey));
        }
      } else {
        throw UnsupportedError('package install is wired in Task 7');
      }
    } catch (e) {
      emit(state.copyWith(errorMessage: '$e'));
    } finally {
      final next = {...state.busyIds}..remove(skill.key);
      emit(state.copyWith(busyIds: next));
    }
  }
```

`catalog_production.dart` `_skillHit` (line ~337) becomes:

```dart
  static Map<String, Object?> _skillHit(RegistrySkillEntry entry) => {
    'id': entry.key,
    'key': entry.key,
    'name': entry.name,
    'description': entry.description,
    if (entry.install case final GitDirSpec spec) ...{
      'repoOwner': spec.owner,
      'repoName': spec.repo,
      'repoBranch': spec.branch,
      if (spec.directory != null) 'directory': spec.directory,
    },
    if (entry.detailsUrl != null) 'githubUrl': entry.detailsUrl,
  };
```

`skill_discovery_helpers.dart`:

```dart
Set<String> skillInstalledKeys(List<Skill> installed) {
  return installed.expand((s) {
    final keys = <String>{
      '${s.directory.toLowerCase()}:'
          '${(s.repoOwner ?? '').toLowerCase()}:'
          '${(s.repoName ?? '').toLowerCase()}',
    };
    if (s.effectiveOrigin?.kind == SkillOriginKind.package) {
      keys.add(s.id.toLowerCase());
    }
    return keys;
  }).toSet();
}
```

```dart
bool unifiedEntryIsInstalled(
  UnifiedSkillEntry entry,
  Set<String> installedKeys,
) {
  final spec = entry.skill.install;
  final key = switch (spec) {
    GitDirSpec(:final directory, :final owner, :final repo) =>
      directory == null || directory.trim().isEmpty
          ? null
          : '${directory.split('/').last.toLowerCase()}:'
                '${owner.toLowerCase()}:${repo.toLowerCase()}',
    PackageSpec() => entry.skill.key.toLowerCase(),
  };
  return key != null && installedKeys.contains(key);
}

bool unifiedEntryMatchesStatus(
  UnifiedSkillEntry entry,
  Set<String> installedKeys,
  String filterStatus,
) {
  final installed = unifiedEntryIsInstalled(entry, installedKeys);
  if (filterStatus == 'installed' && !installed) return false;
  if (filterStatus == 'uninstalled' && installed) return false;
  return true;
}
```

- [ ] **Step 6: Replace the card**

Delete `client/lib/pages/skills/marketplace_skill_card.dart` and create `client/lib/pages/skills/registry_skill_card.dart`:

```dart
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../models/registry_skill_entry.dart';
import '../../widgets/github_details_button.dart';

class RegistrySkillCard extends StatelessWidget {
  const RegistrySkillCard({
    super.key,
    required this.entry,
    required this.installed,
    required this.busy,
    required this.onInstall,
  });

  final RegistrySkillEntry entry;
  final bool installed;
  final bool busy;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final metrics = entry.metrics;

    return TpCatalogListCard(
      showTags: false,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
          child: Center(
            child: Icon(
              Icons.auto_awesome_outlined,
              size: 20,
              color: cs.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ),
      ),
      title: entry.name,
      source: entry.sourceLabel,
      description: entry.description,
      emptyDescription: l10n.skills.catalogCardNoDescription,
      adoption: TpCatalogMetricView(
        icon: Icons.download_outlined,
        label: l10n.skills.catalogAdoption,
        value: metrics.adoptionCount?.toString(),
        missingValueTooltip: l10n.catalog.metricMissingTooltip,
      ),
      rating: TpCatalogMetricView(
        icon: Icons.star_border,
        label: l10n.catalog.metricRating,
        value: metrics.rating?.toStringAsFixed(1),
        missingValueTooltip: l10n.catalog.metricMissingTooltip,
      ),
      actions: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GithubDetailsButton(
            url: entry.detailsUrl,
            label: l10n.skills.cardDetails,
          ),
          if (installed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                l10n.skills.cardInstalled,
                style: styles.smSemiboldColored(const Color(0xFF15803D)),
              ),
            )
          else
            FilledButton.tonal(
              onPressed: busy ? null : onInstall,
              child: busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      entry.isInstalledDirectly
                          ? l10n.skills.cardInstall
                          : l10n.skills.marketplaceAddRepo,
                    ),
            ),
        ],
      ),
    );
  }
}
```

In `skill_discovery_section.dart`, import `registry_skill_card.dart` and replace the list item builder body with:

```dart
                      final entry = filtered[i];
                      return RegistrySkillCard(
                        key: ValueKey('${entry.sourceId}:${entry.skill.key}'),
                        entry: entry.skill,
                        installed: unifiedEntryIsInstalled(
                          entry,
                          installedKeys,
                        ),
                        busy: grid.busyIds.contains(entry.skill.key),
                        onInstall: () => context
                            .read<SkillCubit>()
                            .installUnifiedEntry(entry),
                      );
```

- [ ] **Step 7: Migrate the existing tests**

Mechanical replacements (9 sites from the Files list):

- `MarketplaceSkill(key: …, name: …, description: …, repoOwner: o, repoName: r, directory: d, githubUrl: u)` becomes `RegistrySkillEntry(key: …, name: …, description: …, sourceLabel: 'test', detailUrl: u, install: GitDirSpec(owner: o, repo: r, directory: d))`.
- Tests asserting `metrics`/`isInstalledDirectly` keep working through `RegistrySkillEntry`.
- `client/test/pages/skills/skill_discovery_section_test.dart` imports `registry_skill_card.dart` (and `registry_skill_entry.dart`).
- `client/test/cubits/skill_cubit_test.dart`: `_marketplaceSkill(...)` becomes `_registrySkill(...)` returning `RegistrySkillEntry`; replace `UnifiedSkillEntry(skill: …)` construction types accordingly.
- `client/test/services/skill/marketplace/skill_marketplace_source_test.dart` and `skill_catalog_metrics_mapping_test.dart` move to asserting `RegistrySkillEntry`/`GitDirSpec` (or are deleted if they only covered `MarketplaceSkill`); delete only after confirming no other behavior is lost.

- [ ] **Step 8: Run tests to verify they pass**

Run: `cd client && flutter analyze && dart run tool/run_tests.dart test/models/registry_skill_entry_test.dart test/services/skill/registry test/services/skill/marketplace test/services/skill/skill_catalog_metrics_mapping_test.dart test/cubits/skill_unified_discovery_test.dart test/cubits/skill_cubit_test.dart test/pages/skills`
Expected: analyze clean; all listed tests PASS.

- [ ] **Step 9: Commit**

```bash
git add client/lib/models/registry_skill_entry.dart client/lib/models/unified_skill_entry.dart client/lib/services/skill client/lib/services/catalog/catalog_production.dart client/lib/cubits/skill_cubit.dart client/lib/pages/skills client/test
git commit -m "refactor(skills): migrate discovery to origin-neutral registry entries"
```

---

### Task 4: `PACKAGE` instruction in the install AST

**Files:**
- Modify: `client/packages/teampilot-agent-api/lib/src/models/skill_pack_instruction.dart`
- Modify: `client/packages/teampilot-agent-api/lib/src/models/skill.dart` (`_discoverableInstallToJson`)
- Test: `client/test/models/skill_pack_instruction_package_test.dart` (create)

**Interfaces:**
- Consumes: nothing.
- Produces: `PackageInstruction({required url, sha256, id, version, registryId, slug, primaryDirectory, optional = false})`; parsable from `{'PACKAGE': 'https://…zip'}` or `{'PACKAGE': {...}}`; `optional: true` is allowed.

- [ ] **Step 1: Write the failing test**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('parses PACKAGE string form', () {
    final parsed = parseSkillPackInstall([
      {'PACKAGE': 'https://cdn.example.com/pdf.zip'},
    ]);
    final step = parsed.single as PackageInstruction;
    expect(step.url, 'https://cdn.example.com/pdf.zip');
    expect(step.optional, isFalse);
  });

  test('parses PACKAGE object form with optional', () {
    final parsed = parseSkillPackInstall([
      {
        'PACKAGE': {
          'url': 'https://cdn.example.com/pdf.zip',
          'sha256': 'abc',
          'id': 'skillHub:pdf',
          'version': '1.2.0',
          'registryId': 'skillHub',
          'slug': 'pdf',
        },
        'optional': true,
      },
    ]);
    final step = parsed.single as PackageInstruction;
    expect(step.sha256, 'abc');
    expect(step.id, 'skillHub:pdf');
    expect(step.version, '1.2.0');
    expect(step.registryId, 'skillHub');
    expect(step.slug, 'pdf');
    expect(step.optional, isTrue);
  });

  test('PACKAGE round-trips through DiscoverableSkill JSON', () {
    const step = PackageInstruction(
      url: 'https://cdn.example.com/pdf.zip',
      id: 'skillHub:pdf',
      version: '1.2.0',
      registryId: 'skillHub',
      slug: 'pdf',
    );
    const d = DiscoverableSkill(
      key: 'skillHub:pdf',
      name: 'pdf',
      description: '',
      directory: '',
      repoOwner: '',
      repoName: '',
      repoBranch: '',
      install: [step],
    );
    final back = DiscoverableSkill.fromJson(d.toJson());
    final restored = back.install!.single as PackageInstruction;
    expect(restored, step);
  });

  test('rejects unknown PACKAGE object keys', () {
    expect(
      () => parseSkillPackInstall([
        {
          'PACKAGE': {'url': 'https://x', 'nope': 1},
        },
      ]),
      throwsFormatException,
    );
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/models/skill_pack_instruction_package_test.dart`
Expected: FAIL — `PackageInstruction` not defined.

- [ ] **Step 3: Write the implementation**

In `skill_pack_instruction.dart`: add `'PACKAGE'` to `_instructionKeys`; allow `optional` for `PACKAGE`; add the class:

```dart
@immutable
final class PackageInstruction extends SkillPackInstruction {
  const PackageInstruction({
    required this.url,
    this.sha256,
    this.id,
    this.version,
    this.registryId,
    this.slug,
    this.primaryDirectory,
    this.optional = false,
  });

  final String url;
  final String? sha256;
  final String? id;
  final String? version;
  final String? registryId;
  final String? slug;
  final String? primaryDirectory;
  final bool optional;

  @override
  bool operator ==(Object other) =>
      other is PackageInstruction &&
      url == other.url &&
      sha256 == other.sha256 &&
      id == other.id &&
      version == other.version &&
      registryId == other.registryId &&
      slug == other.slug &&
      primaryDirectory == other.primaryDirectory &&
      optional == other.optional;

  @override
  int get hashCode => Object.hash(
    url,
    sha256,
    id,
    version,
    registryId,
    slug,
    primaryDirectory,
    optional,
  );
}
```

In `_parseInstructionElement`:

```dart
  if (optional && key != 'RUN' && key != 'SCRIPT' && key != 'PACKAGE') {
    throw FormatException('install[$index] $key: optional not allowed');
  }
```

```dart
    'PACKAGE' => _parsePackage(map['PACKAGE'], index: index, optional: optional),
```

```dart
PackageInstruction _parsePackage(
  Object? raw, {
  required int index,
  required bool optional,
}) {
  String? url;
  String? sha256;
  String? id;
  String? version;
  String? registryId;
  String? slug;
  String? primaryDirectory;
  if (raw is String) {
    url = raw.trim();
  } else if (raw is Map) {
    final map = raw.map((key, value) => MapEntry(key.toString(), value));
    const allowed = {
      'url',
      'sha256',
      'id',
      'version',
      'registryId',
      'slug',
      'primaryDirectory',
    };
    final unknown = map.keys.where((key) => !allowed.contains(key)).toList();
    if (unknown.isNotEmpty) {
      throw FormatException(
        'install[$index] PACKAGE: unknown key ${unknown.first}',
      );
    }
    url = (map['url'] as String?)?.trim();
    sha256 = (map['sha256'] as String?)?.trim();
    id = (map['id'] as String?)?.trim();
    version = (map['version'] as String?)?.trim();
    registryId = (map['registryId'] as String?)?.trim();
    slug = (map['slug'] as String?)?.trim();
    primaryDirectory = (map['primaryDirectory'] as String?)?.trim();
  } else {
    throw FormatException(
      'install[$index] PACKAGE: expected string or object',
    );
  }
  if (url == null || url.isEmpty) {
    throw FormatException('install[$index] PACKAGE: expected non-empty url');
  }
  String? clean(String? value) =>
      value == null || value.isEmpty ? null : value;
  return PackageInstruction(
    url: url,
    sha256: clean(sha256),
    id: clean(id),
    version: clean(version),
    registryId: clean(registryId),
    slug: clean(slug),
    primaryDirectory: clean(primaryDirectory),
    optional: optional,
  );
}
```

In `skill.dart` `_discoverableInstallToJson`, add:

```dart
    PackageInstruction(
      :final url,
      :final sha256,
      :final id,
      :final version,
      :final registryId,
      :final slug,
      :final primaryDirectory,
      :final optional,
    ) =>
      {
        'PACKAGE': {
          'url': url,
          if (sha256 != null && sha256.isNotEmpty) 'sha256': sha256,
          if (id != null && id.isNotEmpty) 'id': id,
          if (version != null && version.isNotEmpty) 'version': version,
          if (registryId != null && registryId.isNotEmpty)
            'registryId': registryId,
          if (slug != null && slug.isNotEmpty) 'slug': slug,
          if (primaryDirectory != null && primaryDirectory.isNotEmpty)
            'primaryDirectory': primaryDirectory,
        },
        if (optional) 'optional': true,
      },
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd client && flutter analyze && dart run tool/run_tests.dart test/models/skill_pack_instruction_package_test.dart`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add client/packages/teampilot-agent-api/lib/src/models/skill_pack_instruction.dart client/packages/teampilot-agent-api/lib/src/models/skill.dart client/test/models/skill_pack_instruction_package_test.dart
git commit -m "feat(skills): add package install instruction to the pack AST"
```

---

### Task 5: Safe package archive, `installPackage`, and engine dispatch

**Files:**
- Create: `client/lib/services/skill/package/skill_package_archive.dart`
- Modify: `client/lib/services/skill/skill_install_service.dart`
- Modify: `client/lib/services/skill/skill_acquisition_engine.dart`
- Test: `client/test/services/skill/package/skill_package_archive_test.dart` (create)
- Test: `client/test/services/skill/skill_package_install_test.dart` (create)
- Test: `client/test/services/skill/skill_acquisition_engine_test.dart` (add one test)

**Interfaces:**
- Consumes: `PackageInstruction` (Task 4), `SkillOrigin` (Task 2).
- Produces:
  - `SkillPackageArchive({http.Client? client})` with `Future<Map<String, Uint8List>> fetch({required String url, String? sha256, String? expectedSlug, String? expectedVersion})` and `Map<String, Uint8List> extract(Uint8List bytes, {...})`.
  - `SkillPackageException(code, [message])`, `SkillPackageErrorCode`.
  - `SkillInstallService.installPackage(PackageInstruction step, {bool overwrite = false, bool enabled = true, int? installedAt})`.
  - `SkillAcquisitionEngine(..., SkillPackageInstallStep? installPackage)` plus public `installPackage(...)` and `PACKAGE` AST dispatch.

- [ ] **Step 1: Write the failing archive test**

```dart
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot/services/skill/package/skill_package_archive.dart';

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.addFile(ArchiveFile.string(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  test('extracts a root SKILL.md and drops _meta.json', () {
    final files = SkillPackageArchive().extract(
      _zip({
        'SKILL.md': '---\nname: pdf\n---\n',
        'README.md': 'readme',
        '_meta.json': '{"slug":"pdf","version":"1.0.0"}',
      }),
      expectedSlug: 'pdf',
      expectedVersion: '1.0.0',
    );
    expect(files.keys, containsAll(['SKILL.md', 'README.md']));
    expect(files.containsKey('_meta.json'), isFalse);
  });

  test('unwraps a single nested root directory', () {
    final files = SkillPackageArchive().extract(
      _zip({
        'pdf-1.0.0/SKILL.md': '---\nname: pdf\n---\n',
        'pdf-1.0.0/docs/a.md': 'a',
      }),
    );
    expect(files.keys, containsAll(['SKILL.md', 'docs/a.md']));
  });

  test('rejects zip-slip and absolute entries', () {
    final archive = SkillPackageArchive();
    expect(
      () => archive.extract(_zip({'SKILL.md': 'x', '../evil.md': 'e'})),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.invalidArchive,
        ),
      ),
    );
    expect(
      () => archive.extract(_zip({'SKILL.md': 'x', '/abs.md': 'e'})),
      throwsA(isA<SkillPackageException>()),
    );
  });

  test('rejects missing SKILL.md and ambiguous roots', () {
    final archive = SkillPackageArchive();
    expect(
      () => archive.extract(_zip({'README.md': 'r'})),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.missingSkillMd,
        ),
      ),
    );
    expect(
      () => archive.extract(
        _zip({'a/SKILL.md': 'x', 'b/SKILL.md': 'y'}),
      ),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.invalidArchive,
        ),
      ),
    );
  });

  test('rejects _meta.json slug or version mismatches', () {
    final bytes = _zip({
      'SKILL.md': 'x',
      '_meta.json': '{"slug":"other","version":"1.0.0"}',
    });
    expect(
      () => SkillPackageArchive().extract(bytes, expectedSlug: 'pdf'),
      throwsA(isA<SkillPackageException>()),
    );
  });

  test('fetch verifies sha256 and rejects http URLs', () async {
    final zip = _zip({'SKILL.md': 'x'});
    final client = MockClient((req) async => http.Response.bytes(zip, 200));
    final archive = SkillPackageArchive(client: client);
    await expectLater(
      archive.fetch(
        url: 'https://cdn.example.com/x.zip',
        sha256: 'deadbeef',
      ),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.hashMismatch,
        ),
      ),
    );
    await expectLater(
      archive.fetch(url: 'http://cdn.example.com/x.zip'),
      throwsA(isA<SkillPackageException>()),
    );
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/skill/package/skill_package_archive_test.dart`
Expected: FAIL — file does not exist.

- [ ] **Step 3: Write the archive implementation**

Create `client/lib/services/skill/package/skill_package_archive.dart`:

```dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

enum SkillPackageErrorCode {
  downloadFailed,
  tooLarge,
  invalidArchive,
  hashMismatch,
  missingSkillMd,
  resolveFailed,
  registryUnavailable,
}

class SkillPackageException implements Exception {
  SkillPackageException(this.code, [this.message = '']);

  final SkillPackageErrorCode code;
  final String message;

  @override
  String toString() =>
      'SkillPackageException(${code.name})'
      '${message.isEmpty ? '' : ': $message'}';
}

class SkillPackageArchive {
  SkillPackageArchive({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  static const int maxDownloadBytes = 20 * 1024 * 1024;
  static const int maxExtractedBytes = 100 * 1024 * 1024;
  static const int maxEntries = 2000;
  static const int maxFileBytes = 20 * 1024 * 1024;

  Future<Map<String, Uint8List>> fetch({
    required String url,
    String? sha256,
    String? expectedSlug,
    String? expectedVersion,
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw SkillPackageException(
        SkillPackageErrorCode.downloadFailed,
        'HTTPS URL required',
      );
    }
    final http.Response resp;
    try {
      resp = await _client.get(uri).timeout(const Duration(seconds: 60));
    } catch (e) {
      throw SkillPackageException(SkillPackageErrorCode.downloadFailed, '$e');
    }
    if (resp.statusCode != 200) {
      throw SkillPackageException(
        SkillPackageErrorCode.downloadFailed,
        'HTTP ${resp.statusCode}',
      );
    }
    final bytes = resp.bodyBytes;
    if (bytes.length > maxDownloadBytes) {
      throw SkillPackageException(SkillPackageErrorCode.tooLarge);
    }
    final expectedHash = sha256?.trim();
    if (expectedHash != null && expectedHash.isNotEmpty) {
      final actual = sha256.convert(bytes).toString();
      if (actual.toLowerCase() != expectedHash.toLowerCase()) {
        throw SkillPackageException(SkillPackageErrorCode.hashMismatch);
      }
    }
    return extract(
      bytes,
      expectedSlug: expectedSlug,
      expectedVersion: expectedVersion,
    );
  }

  Map<String, Uint8List> extract(
    Uint8List bytes, {
    String? expectedSlug,
    String? expectedVersion,
  }) {
    final Archive decoded;
    try {
      decoded = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      throw SkillPackageException(SkillPackageErrorCode.invalidArchive, '$e');
    }
    final files = <String, Uint8List>{};
    var total = 0;
    for (final entry in decoded) {
      if (entry.isDirectory) continue;
      if (entry.isSymbolicLink) {
        throw SkillPackageException(
          SkillPackageErrorCode.invalidArchive,
          'symlink ${entry.name}',
        );
      }
      final name = entry.name.replaceAll('\\', '/');
      final segments = name.split('/');
      if (segments.contains('__MACOSX')) continue;
      if (!_isSafeRelative(name)) {
        throw SkillPackageException(
          SkillPackageErrorCode.invalidArchive,
          'unsafe path $name',
        );
      }
      final content = entry.readBytes();
      if (content == null) continue;
      if (content.length > maxFileBytes) {
        throw SkillPackageException(SkillPackageErrorCode.tooLarge, name);
      }
      total += content.length;
      if (total > maxExtractedBytes || files.length >= maxEntries) {
        throw SkillPackageException(SkillPackageErrorCode.tooLarge);
      }
      final normalized = segments
          .where((s) => s.isNotEmpty && s != '.')
          .join('/');
      if (normalized.isEmpty) continue;
      files[normalized] = content;
    }
    return _unwrapSkillRoot(
      files,
      expectedSlug: expectedSlug,
      expectedVersion: expectedVersion,
    );
  }

  static bool _isSafeRelative(String name) {
    if (name.isEmpty || name.startsWith('/')) return false;
    if (name.length >= 2 && name[1] == ':') return false;
    return !name.split('/').contains('..');
  }

  Map<String, Uint8List> _unwrapSkillRoot(
    Map<String, Uint8List> files, {
    String? expectedSlug,
    String? expectedVersion,
  }) {
    String? bestRoot;
    var bestDepth = 1 << 30;
    var ambiguous = false;
    for (final name in files.keys) {
      final segments = name.split('/');
      if (segments.last != 'SKILL.md') continue;
      final depth = segments.length - 1;
      final root = depth == 0 ? '' : segments.take(depth).join('/');
      if (depth < bestDepth) {
        bestDepth = depth;
        bestRoot = root;
        ambiguous = false;
      } else if (depth == bestDepth && root != bestRoot) {
        ambiguous = true;
      }
    }
    if (bestRoot == null) {
      throw SkillPackageException(SkillPackageErrorCode.missingSkillMd);
    }
    if (ambiguous) {
      throw SkillPackageException(
        SkillPackageErrorCode.invalidArchive,
        'multiple skill roots',
      );
    }
    final prefix = bestRoot.isEmpty ? '' : '$bestRoot/';
    final out = <String, Uint8List>{};
    for (final entry in files.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final rel = entry.key.substring(prefix.length);
      if (rel == '_meta.json') {
        _validateMeta(
          entry.value,
          expectedSlug: expectedSlug,
          expectedVersion: expectedVersion,
        );
        continue;
      }
      out[rel] = entry.value;
    }
    if (!out.containsKey('SKILL.md')) {
      throw SkillPackageException(SkillPackageErrorCode.missingSkillMd);
    }
    return out;
  }

  static void _validateMeta(
    Uint8List bytes, {
    String? expectedSlug,
    String? expectedVersion,
  }) {
    final Map<String, Object?> meta;
    try {
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map) throw const FormatException('not an object');
      meta = raw.cast<String, Object?>();
    } catch (e) {
      throw SkillPackageException(
        SkillPackageErrorCode.invalidArchive,
        '_meta.json: $e',
      );
    }
    final slug = expectedSlug?.trim();
    if (slug != null && slug.isNotEmpty && meta['slug'] != slug) {
      throw SkillPackageException(
        SkillPackageErrorCode.invalidArchive,
        '_meta.json slug mismatch',
      );
    }
    final version = expectedVersion?.trim();
    if (version != null && version.isNotEmpty && meta['version'] != version) {
      throw SkillPackageException(
        SkillPackageErrorCode.invalidArchive,
        '_meta.json version mismatch',
      );
    }
  }
}
```

- [ ] **Step 4: Add `installPackage` to `SkillInstallService`**

Constructor (line ~25) gains `SkillPackageArchive? packageArchive` and the initializer:

```dart
  SkillInstallService({
    required HomeStorage storage,
    required this.manifest,
    SkillFetchService? fetch,
    SkillRepoDiskCacheService? repoCache,
    SkillPackageArchive? packageArchive,
  }) : _storage = storage,
       fetch = fetch ?? SkillFetchService(),
       repoCache =
           repoCache ??
           SkillRepoDiskCacheService(storage: storage, fetch: fetch),
       _packageArchive = packageArchive ?? SkillPackageArchive();
```

Fields:

```dart
  final SkillPackageArchive _packageArchive;
```

Add after `installLocal`:

```dart
  static String? _nonEmpty(String? value) {
    final t = value?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  static String _safeSkillId(String raw) =>
      raw.replaceAll(RegExp(r'[^A-Za-z0-9._:-]'), '-');

  String _packageSkillId(PackageInstruction step) {
    final explicit = _nonEmpty(step.id);
    if (explicit != null) return _safeSkillId(explicit);
    final registryId = _nonEmpty(step.registryId);
    final slug = _nonEmpty(step.slug);
    if (registryId != null && slug != null) {
      return _safeSkillId('$registryId:$slug');
    }
    throw SkillPackageException(
      SkillPackageErrorCode.resolveFailed,
      'package id missing',
    );
  }

  Future<Skill> installPackage(
    PackageInstruction step, {
    bool overwrite = false,
    bool enabled = true,
    int? installedAt,
  }) async {
    final id = _packageSkillId(step);
    final directory = id.replaceAll(':', '-');
    final registryId = _nonEmpty(step.registryId);
    final slug = _nonEmpty(step.slug);
    final files = await _packageArchive.fetch(
      url: step.url,
      sha256: _nonEmpty(step.sha256),
      expectedSlug: slug,
      expectedVersion: _nonEmpty(step.version),
    );
    final skillMd = files['SKILL.md'];
    if (skillMd == null) {
      throw SkillPackageException(SkillPackageErrorCode.missingSkillMd);
    }
    final fm = parseSkillFrontmatter(String.fromCharCodes(skillMd));
    return installLocal(
      basename: directory,
      files: files,
      repoOwner: null,
      repoName: null,
      repoBranch: null,
      readmeUrl: null,
      name: fm.name,
      description: fm.description,
      overwrite: overwrite,
      idOverride: id,
      origin: registryId == null || slug == null
          ? null
          : SkillOrigin.package(
              registryId: registryId,
              slug: slug,
              version: _nonEmpty(step.version),
            ),
      enabled: enabled,
      installedAt: installedAt,
    );
  }
```

Add the import:

```dart
import './package/skill_package_archive.dart';
```

- [ ] **Step 5: Write the failing install test**

Create `client/test/services/skill/skill_package_install_test.dart`:

```dart
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/skill/package/skill_package_archive.dart';
import 'package:teampilot/services/skill/skill_install_service.dart';
import 'package:teampilot/services/skill/skill_manifest_service.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../support/test_runtime_context.dart';

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.addFile(ArchiveFile.string(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  late Directory tmp;
  late SkillManifestService manifest;
  late SkillInstallService svc;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('skill_pkg_install_');
    final paths = AppPaths(tmp.path);
    final fs = LocalFilesystem(
      pathContext: AppPaths.pathContextForDataRoot(paths.basePath),
    );
    installTestHomeStorage(
      filesystem: fs,
      paths: paths,
      home: tmp.path,
      cwd: tmp.path,
    );
    final storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: paths,
      home: tmp.path,
      cwd: tmp.path,
    );
    manifest = SkillManifestService(rootDir: tmp.path, storage: storage);
    svc = SkillInstallService(
      storage: storage,
      manifest: manifest,
      packageArchive: SkillPackageArchive(
        client: MockClient(
          (_) async => http.Response.bytes(
            _zip({
              'SKILL.md': '---\nname: PDF\ndescription: d\n---\n',
              '_meta.json': '{"slug":"pdf","version":"1.0.0"}',
            }),
            200,
          ),
        ),
      ),
    );
  });

  tearDown(() {
    resetTestHomeStorage();
    AppPathsBootstrapper.resetForTesting();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('installPackage writes files and persists package origin', () async {
    const step = PackageInstruction(
      url: 'https://cdn.example.com/pdf.zip',
      id: 'skillHub:pdf',
      version: '1.0.0',
      registryId: 'skillHub',
      slug: 'pdf',
    );
    final skill = await svc.installPackage(step);
    expect(skill.id, 'skillHub:pdf');
    expect(skill.directory, 'skillHub-pdf');
    expect(skill.name, 'PDF');
    expect(skill.origin?.kind, SkillOriginKind.package);
    expect(skill.origin?.version, '1.0.0');
    final installed = await manifest.loadSkills();
    expect(installed.single.id, 'skillHub:pdf');
  });

  test('installPackage without overwrite refuses to clobber', () async {
    const step = PackageInstruction(
      url: 'https://cdn.example.com/pdf.zip',
      id: 'skillHub:pdf',
      version: '1.0.0',
      registryId: 'skillHub',
      slug: 'pdf',
    );
    await svc.installPackage(step);
    await expectLater(
      svc.installPackage(step),
      throwsA(isA<SkillInstallException>()),
    );
  });
}
```

Run: `cd client && dart run tool/run_tests.dart test/services/skill/package/skill_package_archive_test.dart test/services/skill/skill_package_install_test.dart`
Expected: PASS.

- [ ] **Step 6: Wire `PACKAGE` into the engine**

In `skill_acquisition_engine.dart`:

```dart
typedef SkillPackageInstallStep =
    Future<Skill> Function(
      PackageInstruction step, {
      bool overwrite,
      bool enabled,
      int? installedAt,
    });
```

Constructor gains `SkillPackageInstallStep? installPackage` and the initializer (mirrors the existing default `registerDirectory`):

```dart
       _packageInstaller =
           installPackage ??
           SkillInstallService(
             storage: storage,
             manifest: SkillManifestService(storage: storage),
           ).installPackage,
```

Field:

```dart
  final SkillPackageInstallStep _packageInstaller;
```

Public entry point:

```dart
  Future<Skill> installPackage(
    PackageInstruction step, {
    bool overwrite = false,
    bool enabled = true,
    int? installedAt,
  }) => _packageInstaller(
    step,
    overwrite: overwrite,
    enabled: enabled,
    installedAt: installedAt,
  );
```

Add `PackageInstruction() => _onPackage(step, ctx, index: index),` to `_dispatch`, extend the optional-instruction check in `_runInstall` to include `PackageInstruction`, and add:

```dart
  Future<_InstrResult> _onPackage(
    PackageInstruction step,
    SkillAcquireContext ctx, {
    required int index,
  }) async {
    try {
      final skill = await _packageInstaller(step, overwrite: ctx.overwrite);
      if (!ctx.installedSkillIds.contains(skill.id)) {
        ctx.installedSkillIds.add(skill.id);
      }
      return _InstrResult.ok;
    } on SkillPackageException catch (e) {
      return _InstrResult(
        success: false,
        message: 'install[$index] PACKAGE: ${e.code.name}'
            '${e.message.isEmpty ? '' : ' ${e.message}'}',
      );
    } catch (e) {
      return _InstrResult(
        success: false,
        message: 'install[$index] PACKAGE: $e',
      );
    }
  }
```

Import `package/skill_package_archive.dart`.

- [ ] **Step 7: Add the engine test**

In `client/test/services/skill/skill_acquisition_engine_test.dart`:

```dart
  test('PACKAGE installs via the injected package installer', () async {
    final calls = <PackageInstruction>[];
    final engine = SkillAcquisitionEngine(
      storage: buildTestHomeStorage(),
      installGitDir: (d, {bool overwrite = false, String? idOverride}) async {
        throw StateError('unexpected git install');
      },
      installPackage:
          (
            step, {
            bool overwrite = false,
            bool enabled = true,
            int? installedAt,
          }) async {
            calls.add(step);
            return Skill(
              id: step.id ?? '',
              name: step.slug ?? '',
              description: '',
              directory: 'dir',
              installedAt: 1,
              updatedAt: 1,
            );
          },
    );
    const discovery = DiscoverableSkill(
      key: 'skillHub:pdf',
      name: 'pdf',
      description: '',
      directory: '',
      repoOwner: '',
      repoName: '',
      repoBranch: '',
      id: 'skillHub:pdf',
      install: [
        PackageInstruction(
          url: 'https://cdn.example.com/pdf.zip',
          id: 'skillHub:pdf',
          version: '1.0.0',
          registryId: 'skillHub',
          slug: 'pdf',
        ),
      ],
    );
    final result = await engine.installDiscoverable(discovery);
    expect(result.success, isTrue);
    expect(result.installedSkillIds, ['skillHub:pdf']);
    expect(calls.single.url, 'https://cdn.example.com/pdf.zip');
  });
```

Run: `cd client && dart run tool/run_tests.dart test/services/skill/skill_acquisition_engine_test.dart`
Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add client/lib/services/skill/package client/lib/services/skill/skill_install_service.dart client/lib/services/skill/skill_acquisition_engine.dart client/test/services/skill
git commit -m "feat(skills): install skill packages from bounded, zip-slip-safe archives"
```

---

### Task 6: `SkillHubRegistrySource`, resolver lookup, and factory

**Files:**
- Create: `client/lib/services/skill/package/skill_package_resolver.dart`
- Create: `client/lib/services/skill/registry/skillhub_registry_source.dart`
- Modify: `client/lib/services/skill/registry/skill_registry_factory.dart`
- Test: `client/test/services/skill/registry/skillhub_registry_source_test.dart` (create)
- Test: `client/test/services/skill/registry/skill_registry_factory_test.dart` (create)

**Interfaces:**
- Consumes: `RegistrySkillEntry`, `PackageSpec` (Task 3); `SkillPackageException` (Task 5); `SkillRegistrySourceConfig` (Task 1).
- Produces:
  - `SkillPackageInstallPlan({required version, required downloadUrl, sha256})`
  - `abstract interface class SkillPackageResolver { Future<SkillPackageInstallPlan> resolvePackage(String slug); }`
  - `typedef SkillPackageResolverLookup = Future<SkillPackageResolver?> Function(String registryId);`
  - `SkillHubRegistrySource implements SkillRegistrySource, SkillPackageResolver`.
  - `SkillRegistryFactory.resolverLookup(SkillRegistryConfigService)`.

- [ ] **Step 1: Write the failing source test**

```dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot/models/registry_skill_entry.dart';
import 'package:teampilot/models/skill_registry_source.dart';
import 'package:teampilot/services/skill/marketplace/skill_marketplace_source.dart';
import 'package:teampilot/services/skill/package/skill_package_archive.dart';
import 'package:teampilot/services/skill/registry/skill_registry_source.dart';
import 'package:teampilot/services/skill/registry/skillhub_registry_source.dart';

SkillHubRegistrySource _source(MockClient client, {String? token}) =>
    SkillHubRegistrySource(
      SkillRegistrySourceConfig(
        id: 'skillHub',
        kind: SkillRegistryKind.api,
        label: 'SkillHub',
        protocol: SkillRegistryProtocol.skillhub,
        baseUrl: 'https://skill.example.com',
        apiToken: token,
      ),
      client: client,
    );

void main() {
  test('search maps items to package entries and paginates by page', () async {
    final requests = <http.Request>[];
    final client = MockClient((req) async {
      requests.add(req);
      return http.Response(
        json.encode({
          'items': [
            {
              'slug': 'pdf',
              'displayName': 'PDF Toolkit',
              'summary': 'work with pdfs',
              'stats': {'installs': 12},
              'updatedAt': '2026-12-01T00:00:00Z',
              'latestVersion': {'version': '1.3.0'},
            },
          ],
          'nextCursor': 'c2',
        }),
        200,
      );
    });
    final page = await _source(client, token: 'secret').search(
      const SkillRegistryQuery(query: 'pdf', page: 2, limit: 10),
    );
    final url = requests.single.url;
    expect(url.path, '/api/v1/skills');
    expect(url.queryParameters['query'], 'pdf');
    expect(url.queryParameters['page'], '2');
    expect(url.queryParameters['limit'], '10');
    expect(requests.single.headers['Authorization'], 'Bearer secret');

    final entry = page.entries.single;
    expect(entry.key, 'skillHub:pdf');
    expect(entry.name, 'PDF Toolkit');
    expect(entry.detailUrl, 'https://skill.example.com/skills/pdf');
    expect(entry.metrics.adoptionCount, 12);
    final spec = entry.install as PackageSpec;
    expect(spec.registryId, 'skillHub');
    expect(spec.slug, 'pdf');
    expect(spec.version, '1.3.0');
    expect(page.hasNext, isTrue);
  });

  test('resolvePackage returns archive plan', () async {
    final client = MockClient(
      (req) async => http.Response(
        json.encode({
          'ok': true,
          'slug': 'pdf',
          'installKind': 'archive',
          'archive': {
            'version': '1.3.0',
            'downloadUrl': 'https://cdn.example.com/pdf-1.3.0.zip',
          },
        }),
        200,
      ),
    );
    final plan = await _source(client).resolvePackage('pdf');
    expect(plan.version, '1.3.0');
    expect(plan.downloadUrl, 'https://cdn.example.com/pdf-1.3.0.zip');
  });

  test('401 surfaces MarketplaceAuthException', () async {
    final client = MockClient((_) async => http.Response('no', 401));
    await expectLater(
      _source(client).search(const SkillRegistryQuery()),
      throwsA(isA<MarketplaceAuthException>()),
    );
  });

  test('404 resolve surfaces resolveFailed', () async {
    final client = MockClient((_) async => http.Response('no', 404));
    await expectLater(
      _source(client).resolvePackage('missing'),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.resolveFailed,
        ),
      ),
    );
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/skill/registry/skillhub_registry_source_test.dart`
Expected: FAIL — source file missing.

- [ ] **Step 3: Implement resolver types and the source**

Create `client/lib/services/skill/package/skill_package_resolver.dart`:

```dart
class SkillPackageInstallPlan {
  const SkillPackageInstallPlan({
    required this.version,
    required this.downloadUrl,
    this.sha256,
  });

  final String version;
  final String downloadUrl;
  final String? sha256;
}

abstract interface class SkillPackageResolver {
  Future<SkillPackageInstallPlan> resolvePackage(String slug);
}

typedef SkillPackageResolverLookup =
    Future<SkillPackageResolver?> Function(String registryId);
```

Create `client/lib/services/skill/registry/skillhub_registry_source.dart`:

```dart
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/registry_skill_entry.dart';
import '../../../models/skill_registry_source.dart';
import '../marketplace/skill_marketplace_source.dart';
import '../package/skill_package_archive.dart';
import '../package/skill_package_resolver.dart';
import 'skill_registry_source.dart';

class SkillHubRegistrySource
    implements SkillRegistrySource, SkillPackageResolver {
  SkillHubRegistrySource(this.config, {http.Client? client})
    : _client = client ?? http.Client();

  final SkillRegistrySourceConfig config;
  final http.Client _client;

  String get _baseUrl {
    final url = config.baseUrlOrDefault;
    return url.endsWith('/') ? url.substring(0, url.length - 1) : url;
  }

  @override
  String get id => config.id;

  @override
  String get label => config.label;

  @override
  bool get enabled => config.enabled;

  @override
  SkillRegistryKind get kind => SkillRegistryKind.api;

  @override
  MarketplaceCapabilities get capabilities => const MarketplaceCapabilities();

  @override
  Future<SkillRegistryPage> search(SkillRegistryQuery query) async {
    final uri = Uri.parse('$_baseUrl/api/v1/skills').replace(
      queryParameters: {
        if (query.query.trim().isNotEmpty) 'query': query.query.trim(),
        'page': '${query.page}',
        'limit': '${query.limit}',
      },
    );
    final body = await _getJson(uri);
    final rawItems = body['items'];
    final entries = <RegistrySkillEntry>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final m = raw.cast<String, Object?>();
        final slug = (m['slug'] as String?)?.trim() ?? '';
        if (slug.isEmpty) continue;
        final stats = (m['stats'] as Map?)?.cast<String, Object?>() ?? const {};
        final latest =
            (m['latestVersion'] as Map?)?.cast<String, Object?>() ?? const {};
        final display = (m['displayName'] as String?)?.trim();
        entries.add(
          RegistrySkillEntry(
            key: '${config.id}:$slug',
            name: display == null || display.isEmpty ? slug : display,
            description: (m['summary'] as String?) ?? '',
            sourceLabel: config.label,
            detailUrl: '$_baseUrl/skills/$slug',
            metrics: CatalogMetrics(
              adoptionCount: (stats['installs'] as num?)?.toInt(),
              rating: (stats['rating'] as num?)?.toDouble(),
              ratingCount: (stats['ratingCount'] as num?)?.toInt(),
              updatedAtMs: _epochMilliseconds(m['updatedAt']),
            ),
            install: PackageSpec(
              registryId: config.id,
              slug: slug,
              version: (latest['version'] as String?)?.trim(),
            ),
          ),
        );
      }
    }
    return SkillRegistryPage(
      entries: entries,
      hasNext: body['nextCursor'] != null,
    );
  }

  @override
  Future<SkillPackageInstallPlan> resolvePackage(String slug) async {
    final trimmed = slug.trim();
    if (trimmed.isEmpty) {
      throw SkillPackageException(
        SkillPackageErrorCode.resolveFailed,
        'empty slug',
      );
    }
    final uri = Uri.parse(
      '$_baseUrl/api/v1/skills/${Uri.encodeComponent(trimmed)}/install',
    );
    final Map<String, Object?> body;
    try {
      body = await _getJson(uri);
    } on MarketplaceAuthException catch (e) {
      throw SkillPackageException(
        SkillPackageErrorCode.resolveFailed,
        e.message,
      );
    } on MarketplaceFetchException catch (e) {
      throw SkillPackageException(
        SkillPackageErrorCode.resolveFailed,
        e.message,
      );
    }
    final archive = (body['archive'] as Map?)?.cast<String, Object?>();
    final version = (archive?['version'] as String?)?.trim();
    final downloadUrl = (archive?['downloadUrl'] as String?)?.trim();
    if (body['ok'] != true ||
        version == null ||
        version.isEmpty ||
        downloadUrl == null ||
        downloadUrl.isEmpty) {
      throw SkillPackageException(
        SkillPackageErrorCode.resolveFailed,
        'malformed install plan',
      );
    }
    return SkillPackageInstallPlan(
      version: version,
      downloadUrl: downloadUrl,
    );
  }

  @override
  Future<void> testConnection() async {
    await search(const SkillRegistryQuery(page: 1, limit: 1));
  }

  @override
  Future<void> setApiKey(String key) async {}

  Future<Map<String, Object?>> _getJson(Uri uri) async {
    final http.Response resp;
    try {
      resp = await _client
          .get(
            uri,
            headers: {
              if (config.hasApiToken)
                'Authorization': 'Bearer ${config.apiToken!.trim()}',
            },
          )
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      throw MarketplaceFetchException('SkillHub network error: $e', e);
    }
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw MarketplaceAuthException('SkillHub HTTP ${resp.statusCode}');
    }
    if (resp.statusCode != 200) {
      throw MarketplaceFetchException('SkillHub HTTP ${resp.statusCode}');
    }
    try {
      final decoded = json.decode(resp.body);
      if (decoded is! Map) throw const FormatException('expected object');
      return decoded.cast<String, Object?>();
    } catch (e) {
      throw MarketplaceFetchException('SkillHub parse error: $e', e);
    }
  }

  static int? _epochMilliseconds(Object? value) {
    if (value == null) return null;
    final numeric = value is num ? value.toInt() : int.tryParse('$value');
    if (numeric != null) {
      return numeric.abs() < 100000000000 ? numeric * 1000 : numeric;
    }
    return DateTime.tryParse('$value')?.millisecondsSinceEpoch;
  }
}
```

In `skill_registry_factory.dart`, add imports and branch:

```dart
import '../package/skill_package_resolver.dart';
import 'skill_registry_config_service.dart';
import 'skillhub_registry_source.dart';
```

```dart
  static List<SkillRegistrySource> build(
    SkillRegistriesConfig config, {
    required SkillRepository repository,
    http.Client? client,
  }) => [
    for (final c in config.sources)
      if (c.kind == SkillRegistryKind.api)
        c.protocol == SkillRegistryProtocol.skillhub
            ? SkillHubRegistrySource(c, client: client)
            : ApiRegistrySource(c, client: client)
      else
        GitRepoRegistrySource(
          c,
          discoverableProvider: () => repository.readCachedDiscoverable(
            SkillRepo(
              owner: c.gitOwner ?? '',
              name: c.gitName ?? '',
              branch: c.gitBranch ?? 'main',
            ),
          ),
          syncNow: () async {
            await repository.syncRepoCache(
              SkillRepo(
                owner: c.gitOwner ?? '',
                name: c.gitName ?? '',
                branch: c.gitBranch ?? 'main',
              ),
              force: true,
            );
          },
        ),
  ];

  static SkillPackageResolverLookup resolverLookup(
    SkillRegistryConfigService configService,
  ) {
    return (id) async {
      final config = await configService.load();
      final cfg = config.byId(id);
      if (cfg == null ||
          !cfg.enabled ||
          cfg.kind != SkillRegistryKind.api ||
          cfg.protocol != SkillRegistryProtocol.skillhub) {
        return null;
      }
      return SkillHubRegistrySource(cfg);
    };
  }
```

- [ ] **Step 4: Add the factory lookup test**

`client/test/services/skill/registry/skill_registry_factory_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/skill_registry_source.dart';
import 'package:teampilot/services/skill/registry/skill_registry_config_service.dart';
import 'package:teampilot/services/skill/registry/skill_registry_factory.dart';

import '../../../support/test_runtime_context.dart';

void main() {
  test('resolver lookup returns SkillHub only while enabled', () async {
    final cfg = SkillRegistryConfigService(storage: fakeHomeStorage());
    await cfg.save(
      SkillRegistriesConfig(
        sources: [
          SkillRegistrySourceConfig(
            id: 'skillHub',
            kind: SkillRegistryKind.api,
            label: 'SkillHub',
            protocol: SkillRegistryProtocol.skillhub,
            baseUrl: 'https://skill.example.com',
          ),
        ],
      ),
    );
    final lookup = SkillRegistryFactory.resolverLookup(cfg);
    expect(await lookup('skillHub'), isNotNull);

    await cfg.save(
      SkillRegistriesConfig(
        sources: [
          SkillRegistrySourceConfig(
            id: 'skillHub',
            kind: SkillRegistryKind.api,
            label: 'SkillHub',
            protocol: SkillRegistryProtocol.skillhub,
            baseUrl: 'https://skill.example.com',
            enabled: false,
          ),
        ],
      ),
    );
    expect(await lookup('skillHub'), isNull);
    expect(await lookup('missing'), isNull);
  });
}
```

Run: `cd client && dart run tool/run_tests.dart test/services/skill/registry/skillhub_registry_source_test.dart test/services/skill/registry/skill_registry_factory_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/skill/package/skill_package_resolver.dart client/lib/services/skill/registry/skillhub_registry_source.dart client/lib/services/skill/registry/skill_registry_factory.dart client/lib/services/skill/marketplace/skill_marketplace_source.dart client/test/services/skill/registry
git commit -m "feat(skills): add skillhub registry source and package resolver lookup"
```

---

### Task 7: Cubit dispatch, l10n, and discovery/registry UI

**Files:**
- Modify: `client/lib/cubits/skill_cubit.dart`
- Create: `client/lib/pages/skills/skill_error_text.dart`
- Modify: `client/lib/pages/skills/skill_management_page.dart`
- Modify: `client/lib/pages/skills/skill_registries_section.dart`
- Modify: `client/lib/pages/skills/skill_discovery_section.dart` (error text only)
- Modify: `client/lib/i18n/skills_en.i18n.json`, `client/lib/i18n/skills_zh.i18n.json`
- Test: `client/test/cubits/skill_unified_discovery_test.dart` (add package tests)
- Test: `client/test/pages/skills/skill_registries_section_test.dart` (add SkillHub assertions if the file exists; otherwise the widget tests in that folder cover the rows)

**Interfaces:**
- Consumes: `PackageSpec`, `SkillPackageResolver` (Task 6), engine `installPackage` (Task 5).
- Produces:
  - `SkillCubit.installUnifiedEntry` handles both specs.
  - `SkillCubit.packageError*Key` sentinels and `registryAuthRequiredKey`.
  - `skillErrorText(BuildContext, String)` l10n mapper.
  - Registry UI treats `skillHub` as built-in, shows a token field for it, and offers SkillHub in the add-source protocol list.

- [ ] **Step 1: Add l10n keys**

Add to both `client/lib/i18n/skills_en.i18n.json` and `skills_zh.i18n.json`:

English:

```json
  "packageErrorDownloadFailed": "Could not download the skill package.",
  "packageErrorHashMismatch": "The skill package failed integrity validation.",
  "packageErrorInvalidArchive": "The skill package is not a valid archive.",
  "packageErrorMissingSkillMd": "The skill package does not contain SKILL.md.",
  "packageErrorRegistryUnavailable": "The source for this skill is disabled or missing.",
  "packageErrorResolveFailed": "Could not resolve the skill package for this source.",
  "packageErrorTooLarge": "The skill package is too large.",
  "registryAuthRequired": "This source requires an API token.",
  "registryProtocolSkillhub": "SkillHub compatible",
  "registryTokenHint": "Optional. Required for restricted skills or private instances."
```

Chinese:

```json
  "packageErrorDownloadFailed": "无法下载技能包。",
  "packageErrorHashMismatch": "技能包完整性校验失败。",
  "packageErrorInvalidArchive": "技能包不是有效的压缩包。",
  "packageErrorMissingSkillMd": "技能包中缺少 SKILL.md。",
  "packageErrorRegistryUnavailable": "该技能的来源已禁用或不存在。",
  "packageErrorResolveFailed": "无法从该来源解析技能包。",
  "packageErrorTooLarge": "技能包过大。",
  "registryAuthRequired": "该来源需要 API Token。",
  "registryProtocolSkillhub": "SkillHub 兼容",
  "registryTokenHint": "可选。受限技能或私有实例需要填写。"
```

Run: `cd client && dart run tool/generate_l10n.dart`
Expected: generation succeeds with en/zh key parity.

- [ ] **Step 2: Write the failing cubit tests**

Add to `client/test/cubits/skill_unified_discovery_test.dart`:

```dart
class _FixedEntryRegistry implements SkillRegistrySource {
  _FixedEntryRegistry(this.entry);

  final RegistrySkillEntry entry;

  @override
  String get id => 'skillHub';
  @override
  String get label => 'SkillHub';
  @override
  bool get enabled => true;
  @override
  SkillRegistryKind get kind => SkillRegistryKind.api;
  @override
  MarketplaceCapabilities get capabilities => const MarketplaceCapabilities();

  @override
  Future<SkillRegistryPage> search(SkillRegistryQuery q) async =>
      SkillRegistryPage(entries: [entry], hasNext: false);

  @override
  Future<void> testConnection() async {}
  @override
  Future<void> setApiKey(String key) async {}
}

class _PackageRegistry extends _FixedEntryRegistry
    implements SkillPackageResolver {
  _PackageRegistry(super.entry, this.plan);

  final SkillPackageInstallPlan plan;

  @override
  Future<SkillPackageInstallPlan> resolvePackage(String slug) async => plan;
}
```

```dart
  test('installing a package entry resolves the plan and dispatches',
      () async {
    const entry = RegistrySkillEntry(
      key: 'skillHub:pdf',
      name: 'PDF',
      description: 'd',
      sourceLabel: 'SkillHub',
      install: PackageSpec(registryId: 'skillHub', slug: 'pdf'),
    );
    final registry = _PackageRegistry(
      entry,
      const SkillPackageInstallPlan(
        version: '1.0.0',
        downloadUrl: 'https://cdn.example.com/pdf.zip',
      ),
    );
    final calls = <PackageInstruction>[];
    final engine = SkillAcquisitionEngine(
      storage: fakeHomeStorage(),
      installGitDir: (d, {bool overwrite = false, String? idOverride}) async {
        throw StateError('unexpected git install');
      },
      installPackage:
          (
            step, {
            bool overwrite = false,
            bool enabled = true,
            int? installedAt,
          }) async {
            calls.add(step);
            return Skill(
              id: step.id!,
              name: 'PDF',
              description: '',
              directory: 'skillHub-pdf',
              installedAt: 1,
              updatedAt: 1,
            );
          },
    );
    final cubit = SkillCubit(
      repo,
      registryConfigService: cfg,
      initialSources: [registry],
      rebuildSources: (_) => [registry],
      storage: fakeHomeStorage(),
      acquisitionEngine: engine,
    );
    await cubit.installUnifiedEntry(
      const UnifiedSkillEntry(skill: entry, sourceId: 'skillHub'),
    );
    expect(calls.single.url, 'https://cdn.example.com/pdf.zip');
    expect(calls.single.registryId, 'skillHub');
    expect(calls.single.slug, 'pdf');
    expect(cubit.state.errorMessage, isNull);
  });

  test('package entry without a resolver reports the unavailable sentinel',
      () async {
    const entry = RegistrySkillEntry(
      key: 'skillHub:pdf',
      name: 'PDF',
      description: '',
      sourceLabel: 'SkillHub',
      install: PackageSpec(registryId: 'skillHub', slug: 'pdf'),
    );
    final registry = _FixedEntryRegistry(entry);
    final cubit = SkillCubit(
      repo,
      registryConfigService: cfg,
      initialSources: [registry],
      rebuildSources: (_) => [registry],
      storage: fakeHomeStorage(),
      acquisitionEngine: SkillAcquisitionEngine(
        storage: fakeHomeStorage(),
        installGitDir: (d, {bool overwrite = false, String? idOverride}) async {
          throw StateError('unexpected');
        },
        installPackage:
            (
              step, {
              bool overwrite = false,
              bool enabled = true,
              int? installedAt,
            }) async => throw StateError('unexpected'),
      ),
    );
    await cubit.installUnifiedEntry(
      const UnifiedSkillEntry(skill: entry, sourceId: 'skillHub'),
    );
    expect(
      cubit.state.errorMessage,
      SkillCubit.packageErrorRegistryUnavailableKey,
    );
  });
```

Add imports to that test file:

```dart
import 'package:teampilot/models/registry_skill_entry.dart';
import 'package:teampilot/services/skill/package/skill_package_resolver.dart';
import 'package:teampilot/services/skill/skill_acquisition_engine.dart';
```

Also migrate the existing `_FakeRegistry.search` body (from Task 3) so each item is a `RegistrySkillEntry` with `GitDirSpec`.

- [ ] **Step 3: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/cubits/skill_unified_discovery_test.dart`
Expected: FAIL — package dispatch throws `UnsupportedError`.

- [ ] **Step 4: Implement cubit dispatch and sentinels**

In `skill_cubit.dart` add (near `marketplaceRepoAddedNoticeKey`):

```dart
  static const registryAuthRequiredKey = 'skillsRegistryAuthRequired';
  static const packageErrorDownloadFailedKey =
      'skillsPackageErrorDownloadFailed';
  static const packageErrorTooLargeKey = 'skillsPackageErrorTooLarge';
  static const packageErrorInvalidArchiveKey =
      'skillsPackageErrorInvalidArchive';
  static const packageErrorHashMismatchKey = 'skillsPackageErrorHashMismatch';
  static const packageErrorMissingSkillMdKey =
      'skillsPackageErrorMissingSkillMd';
  static const packageErrorResolveFailedKey =
      'skillsPackageErrorResolveFailed';
  static const packageErrorRegistryUnavailableKey =
      'skillsPackageErrorRegistryUnavailable';

  static String packageErrorKey(SkillPackageErrorCode code) => switch (code) {
    SkillPackageErrorCode.downloadFailed => packageErrorDownloadFailedKey,
    SkillPackageErrorCode.tooLarge => packageErrorTooLargeKey,
    SkillPackageErrorCode.invalidArchive => packageErrorInvalidArchiveKey,
    SkillPackageErrorCode.hashMismatch => packageErrorHashMismatchKey,
    SkillPackageErrorCode.missingSkillMd => packageErrorMissingSkillMdKey,
    SkillPackageErrorCode.resolveFailed => packageErrorResolveFailedKey,
    SkillPackageErrorCode.registryUnavailable =>
      packageErrorRegistryUnavailableKey,
  };

  SkillPackageResolver? _packageResolver(String registryId) {
    for (final s in state.sources) {
      if (s.id == registryId && s.enabled && s is SkillPackageResolver) {
        return s;
      }
    }
    return null;
  }
```

Replace `installUnifiedEntry` (the interim version from Task 3) with:

```dart
  Future<void> installUnifiedEntry(UnifiedSkillEntry e) async {
    final skill = e.skill;
    if (state.busyIds.contains(skill.key)) return;
    emit(
      state.copyWith(busyIds: {...state.busyIds, skill.key}, clearError: true),
    );
    try {
      switch (skill.install) {
        case GitDirSpec(
          :final isDirect,
          :final directory,
          :final owner,
          :final repo,
          :final branch,
          :final readmeUrl,
        ):
          if (isDirect) {
            await _acquisitionEngine.installGitDir(
              DiscoverableSkill(
                key: skill.key,
                name: skill.name,
                description: skill.description,
                directory: directory!,
                readmeUrl: readmeUrl ?? skill.detailUrl,
                repoOwner: owner,
                repoName: repo,
                repoBranch: branch,
              ),
            );
            final installed = await _repo.loadInstalled();
            emit(state.copyWith(installed: installed));
          } else {
            final added = await addRegistrySource(
              SkillRegistrySourceConfig(
                id: 'git-$owner-$repo',
                kind: SkillRegistryKind.gitRepo,
                label: '$owner/$repo',
                gitOwner: owner,
                gitName: repo,
                gitBranch: branch,
              ),
            );
            if (added) {
              emit(
                state.copyWith(noticeMessage: marketplaceRepoAddedNoticeKey),
              );
            }
          }
        case PackageSpec(:final registryId, :final slug):
          final resolver = _packageResolver(registryId);
          if (resolver == null) {
            throw SkillPackageException(
              SkillPackageErrorCode.registryUnavailable,
              registryId,
            );
          }
          final plan = await resolver.resolvePackage(slug);
          await _acquisitionEngine.installPackage(
            PackageInstruction(
              url: plan.downloadUrl,
              sha256: plan.sha256,
              id: skill.key,
              version: plan.version,
              registryId: registryId,
              slug: slug,
            ),
          );
          final installed = await _repo.loadInstalled();
          emit(state.copyWith(installed: installed));
      }
    } on SkillPackageException catch (e) {
      appLogger.w('[skills] package install failed: $e');
      emit(state.copyWith(errorMessage: packageErrorKey(e.code)));
    } catch (e) {
      emit(state.copyWith(errorMessage: '$e'));
    } finally {
      final next = {...state.busyIds}..remove(skill.key);
      emit(state.copyWith(busyIds: next));
    }
  }
```

Update `_catalogFailure`:

```dart
    final message = error is MarketplaceQuotaException
        ? marketplaceQuotaErrorKey
        : error is MarketplaceAuthException
        ? registryAuthRequiredKey
        : CatalogErrorSanitizer.sanitize('$error');
```

Add imports: `../../models/registry_skill_entry.dart`, `../services/skill/package/skill_package_archive.dart`, `../services/skill/package/skill_package_resolver.dart` (adjust relative depth to the cubit file).

- [ ] **Step 5: Add the error-text mapper and wire it into the UI**

Create `client/lib/pages/skills/skill_error_text.dart`:

```dart
import 'package:flutter/widgets.dart';

import '../../cubits/skill_cubit.dart';
import '../../l10n/l10n_extensions.dart';

String skillErrorText(BuildContext context, String message) {
  final l10n = context.l10n.skills;
  return switch (message) {
    SkillCubit.registryAuthRequiredKey => l10n.registryAuthRequired,
    SkillCubit.packageErrorDownloadFailedKey => l10n.packageErrorDownloadFailed,
    SkillCubit.packageErrorTooLargeKey => l10n.packageErrorTooLarge,
    SkillCubit.packageErrorInvalidArchiveKey => l10n.packageErrorInvalidArchive,
    SkillCubit.packageErrorHashMismatchKey => l10n.packageErrorHashMismatch,
    SkillCubit.packageErrorMissingSkillMdKey => l10n.packageErrorMissingSkillMd,
    SkillCubit.packageErrorResolveFailedKey => l10n.packageErrorResolveFailed,
    SkillCubit.packageErrorRegistryUnavailableKey =>
      l10n.packageErrorRegistryUnavailable,
    _ => message,
  };
}
```

In `skill_management_page.dart`, import it and change the error listener (line 64):

```dart
            message: skillErrorText(context, state.errorMessage!),
```

In `skill_discovery_section.dart` `_ErrorBody`, import it and use:

```dart
            hint: isQuota ? l10n.skills.mpQuotaHint : skillErrorText(context, error),
```

- [ ] **Step 6: Update registry UI**

In `skill_registries_section.dart`:

- Line 113: `final isBuiltIn = SkillRegistriesConfig.builtInSourceIds.contains(source.id);` (replaces the `skillsSh || skillsMp` check).
- Line ~489: `needsAuth` becomes:

```dart
    final needsAuth =
        source is ApiRegistrySource &&
        (cfg.protocol == SkillRegistryProtocol.skillsMp ||
            cfg.protocol == SkillRegistryProtocol.skillhub);
```

- Line ~548 tooltip: `builtIn ? l10n.skills.registryRemoveTitle : l10n.skills.remove`.
- Edit dialog token block (line ~686):

```dart
            if (widget.config.protocol == SkillRegistryProtocol.skillsMp ||
                widget.config.protocol == SkillRegistryProtocol.skillhub) ...[
              const SizedBox(height: 12),
              TpPasswordInput(
                controller: _tokenCtl,
                decoration: InputDecoration(
                  labelText: l10n.skills.registryTokenLabel,
                  helperText:
                      widget.config.protocol == SkillRegistryProtocol.skillhub
                      ? l10n.skills.registryTokenHint
                      : null,
                ),
              ),
            ],
```

- Add-source protocol picker (line ~225) gets a third tile after SkillsMP:

```dart
              _DialogListTile(
                title: l10n.skills.registryProtocolSkillhub,
                onTap: () =>
                    Navigator.pop(ctx, SkillRegistryProtocol.skillhub),
              ),
```

(Match the surrounding `_DialogListTile` constructor usage exactly.)

- [ ] **Step 7: Run tests**

Run: `cd client && flutter analyze && dart run tool/run_tests.dart test/cubits/skill_unified_discovery_test.dart test/pages/skills`
Expected: analyze clean; tests PASS.

- [ ] **Step 8: Commit**

```bash
git add client/lib/cubits/skill_cubit.dart client/lib/pages/skills client/lib/i18n client/test/cubits/skill_unified_discovery_test.dart client/test/pages/skills
git commit -m "feat(skills): dispatch package installs and surface SkillHub in the UI"
```

---

### Task 8: Package upgrade chain, wiring, and full verification

**Files:**
- Modify: `client/lib/services/skill/skill_install_service.dart`
- Modify: `client/lib/app/bootstrap/catalog_wiring.dart`
- Modify: `client/lib/cubits/skill_cubit.dart` (default engine installer)
- Test: `client/test/services/skill/skill_install_service_test.dart` (add package update tests)
- Verification: analyze + targeted tests + one full suite run.

**Interfaces:**
- Consumes: `SkillPackageResolverLookup` (Task 6), `PackageInstruction` (Task 4), `installPackage` (Task 5), `SkillOrigin` (Task 2).
- Produces: `checkUpdates`/`updateSkill` handle package origins; `SkillInstallService` accepts `packageResolvers`; the engine is wired with `skillInstallService.installPackage`.

- [ ] **Step 1: Write the failing upgrade tests**

Add to `client/test/services/skill/skill_install_service_test.dart` (reuse its `setUp`/`tearDown`; add imports for `dart:typed_data`, `package:archive/archive.dart`, `package:http/http.dart` as `http`, `package:http/testing.dart`, `package:teampilot/services/skill/package/skill_package_archive.dart`, `package:teampilot/services/skill/package/skill_package_resolver.dart`, and `package:teampilot_agent_api/teampilot_agent_api.dart`):

```dart
Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.addFile(ArchiveFile.string(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

class _PlanResolver implements SkillPackageResolver {
  _PlanResolver(this.version);

  String version;

  @override
  Future<SkillPackageInstallPlan> resolvePackage(String slug) async =>
      SkillPackageInstallPlan(
        version: version,
        downloadUrl: 'https://cdn.example.com/$slug-$version.zip',
      );
}

SkillInstallService _packageService({
  required HomeStorage storage,
  required SkillManifestService manifest,
  required String Function() version,
  required SkillPackageResolver? Function(String id) lookup,
}) {
  final client = MockClient(
    (req) async => http.Response.bytes(
      _zip({
        'SKILL.md': '---\nname: PDF\ndescription: d\n---\n',
        '_meta.json': '{"slug":"pdf","version":"${version()}"}',
      }),
      200,
    ),
  );
  return SkillInstallService(
    storage: storage,
    manifest: manifest,
    packageArchive: SkillPackageArchive(client: client),
    packageResolvers: (id) async => lookup(id),
  );
}

const _pdfStep = PackageInstruction(
  url: 'https://cdn.example.com/pdf-1.0.0.zip',
  id: 'skillHub:pdf',
  version: '1.0.0',
  registryId: 'skillHub',
  slug: 'pdf',
);
```

In the file's existing `setUp`, promote the local `final storage = HomeStorage.forTesting(...)` to the file-level `late HomeStorage storage;` declared beside `manifest`.

```dart
  test('checkUpdates compares package versions with semver', () async {
    final resolver = _PlanResolver('1.0.0');
    final pkg = _packageService(
      storage: storage,
      manifest: manifest,
      version: () => resolver.version,
      lookup: (id) => id == 'skillHub' ? resolver : null,
    );
    final installed = await pkg.installPackage(_pdfStep);

    resolver.version = '1.0.0';
    expect(await pkg.checkUpdates([installed]), isEmpty);

    resolver.version = '1.1.0';
    final updates = await pkg.checkUpdates([installed]);
    expect(updates.single.remoteHash, '1.1.0');
    expect(updates.single.currentVersion, '1.0.0');
    expect(updates.single.remoteVersion, '1.1.0');
  });

  test('updateSkill keeps enabled and installedAt and bumps version', () async {
    final resolver = _PlanResolver('1.0.0');
    final pkg = _packageService(
      storage: storage,
      manifest: manifest,
      version: () => resolver.version,
      lookup: (id) => id == 'skillHub' ? resolver : null,
    );
    final installed = await pkg.installPackage(_pdfStep);
    await manifest.upsertSkill(installed.copyWith(enabled: false));

    resolver.version = '1.1.0';
    final updated = await pkg.updateSkill(
      (await manifest.loadSkills()).single,
    );
    expect(updated.enabled, isFalse);
    expect(updated.installedAt, installed.installedAt);
    expect(updated.origin?.version, '1.1.0');
  });

  test('checkUpdates skips package skills whose source is unavailable',
      () async {
    final pkg = SkillInstallService(
      storage: storage,
      manifest: manifest,
      packageResolvers: (_) async => null,
    );
    final installed = Skill(
      id: 'skillHub:pdf',
      name: 'PDF',
      description: '',
      directory: 'skillHub-pdf',
      origin: const SkillOrigin.package(
        registryId: 'skillHub',
        slug: 'pdf',
        version: '1.0.0',
      ),
      installedAt: 1,
      updatedAt: 1,
    );
    expect(await pkg.checkUpdates([installed]), isEmpty);
  });
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/skill/skill_install_service_test.dart`
Expected: FAIL — `packageResolvers` parameter does not exist / package skills are skipped.

- [ ] **Step 3: Implement package checks and updates**

In `skill_install_service.dart`:

```dart
import 'package:pub_semver/pub_semver.dart';
import './package/skill_package_resolver.dart';
```

Constructor gains `SkillPackageResolverLookup? packageResolvers` and stores `_packageResolvers = packageResolvers`.

```dart
  final SkillPackageResolverLookup? _packageResolvers;
```

Helpers:

```dart
  Future<SkillPackageResolver?> _resolverFor(SkillOrigin origin) async {
    final registryId = origin.registryId?.trim() ?? '';
    final lookup = _packageResolvers;
    if (registryId.isEmpty || lookup == null) return null;
    try {
      return await lookup(registryId);
    } catch (e) {
      appLogger.w('[skills] resolver lookup failed for $registryId: $e');
      return null;
    }
  }

  static bool _isNewerVersion(String remote, String? current) {
    final remoteVersion = Version.tryParse(remote.trim());
    if (remoteVersion == null) return remote.trim() != (current ?? '');
    final currentVersion = current == null
        ? null
        : Version.tryParse(current.trim());
    if (currentVersion == null) return true;
    return remoteVersion > currentVersion;
  }
```

Replace `checkUpdates` (line ~416) with:

```dart
  Future<List<SkillUpdateInfo>> checkUpdates(List<Skill> installed) async {
    final updates = <SkillUpdateInfo>[];
    for (final s in installed) {
      final origin = s.effectiveOrigin;
      if (origin?.kind == SkillOriginKind.package) {
        try {
          final resolver = await _resolverFor(origin!);
          if (resolver == null) {
            appLogger.d('[skills] package source unavailable for ${s.id}');
            continue;
          }
          final plan = await resolver.resolvePackage(origin.slug ?? '');
          if (!_isNewerVersion(plan.version, origin.version)) continue;
          updates.add(
            SkillUpdateInfo(
              id: s.id,
              name: s.name,
              currentHash: s.contentHash,
              remoteHash: plan.version,
              currentVersion: origin.version,
              remoteVersion: plan.version,
            ),
          );
        } catch (e) {
          appLogger.w('[skills] package update check failed for ${s.id}: $e');
        }
        continue;
      }
      if (s.repoOwner == null || s.repoName == null || s.repoBranch == null) {
        continue;
      }
      try {
        final remote = await fetch.fetchRawSkillMd(
          owner: s.repoOwner!,
          name: s.repoName!,
          branch: s.repoBranch!,
          directory: s.directory,
        );
        if (remote == null) continue;
        final remoteHash = sha256.convert(utf8.encode(remote)).toString();
        if (remoteHash != s.contentHash) {
          updates.add(
            SkillUpdateInfo(
              id: s.id,
              name: s.name,
              currentHash: s.contentHash,
              remoteHash: remoteHash,
            ),
          );
        }
      } catch (e) {
        appLogger.w('[skills] update check failed for ${s.id}: $e');
      }
    }
    return updates;
  }
```

Replace the opening of `updateSkill` (line ~448) with:

```dart
  Future<Skill> updateSkill(Skill skill) async {
    final origin = skill.effectiveOrigin;
    if (origin?.kind == SkillOriginKind.package) {
      final resolver = await _resolverFor(origin!);
      if (resolver == null) {
        throw SkillInstallException(
          'Skill ${skill.id} source is unavailable',
        );
      }
      final plan = await resolver.resolvePackage(origin.slug ?? '');
      final backup = await uninstall(skill);
      try {
        return await installPackage(
          PackageInstruction(
            url: plan.downloadUrl,
            sha256: plan.sha256,
            id: skill.id,
            version: plan.version,
            registryId: origin.registryId,
            slug: origin.slug,
          ),
          overwrite: true,
          enabled: skill.enabled,
          installedAt: skill.installedAt,
        );
      } catch (e) {
        try {
          await restoreBackup(backup);
        } catch (_) {}
        rethrow;
      }
    }
    if (skill.repoOwner == null ||
        skill.repoName == null ||
        skill.repoBranch == null) {
      throw SkillInstallException(
        'Skill ${skill.id} has no repo origin to update from',
      );
    }
    final backup = await uninstall(skill);
    try {
      final repo = SkillRepo(
        owner: skill.repoOwner!,
        name: skill.repoName!,
        branch: skill.repoBranch!,
      );
      await repoCache.ensureSynced(repo, force: true);
      final cached = await repoCache.readSkillsFromDisk(repo);
      DiscoverableSkill? match;
      for (final d in cached) {
        if (p.basename(d.directory) == skill.directory) {
          match = d;
          break;
        }
      }
      if (match == null) {
        throw SkillInstallException(
          'Could not locate ${skill.directory} in ${repo.fullName}',
        );
      }
      final files = await _loadSkillFiles(repo, match.directory);
      final fm = parseSkillFrontmatter(
        String.fromCharCodes(files['SKILL.md']!),
      );
      return await installLocal(
        basename: skill.directory,
        files: files,
        repoOwner: skill.repoOwner,
        repoName: skill.repoName,
        repoBranch: skill.repoBranch,
        readmeUrl: skill.readmeUrl,
        name: fm.name,
        description: fm.description,
        overwrite: true,
      );
    } catch (e) {
      try {
        await restoreBackup(backup);
      } catch (_) {}
      rethrow;
    }
  }
```

- [ ] **Step 4: Wire resolver lookup and engine installer**

In `client/lib/app/bootstrap/catalog_wiring.dart`:

```dart
import '../../services/skill/registry/skill_registry_config_service.dart';
import '../../services/skill/registry/skill_registry_factory.dart';
```

```dart
  final skillRegistryConfigService = SkillRegistryConfigService(
    storage: storage,
  );
  final skillInstallService = SkillInstallService(
    storage: storage,
    manifest: skillManifest,
    fetch: skillFetch,
    repoCache: skillRepoCache,
    packageResolvers: SkillRegistryFactory.resolverLookup(
      skillRegistryConfigService,
    ),
  );
```

Engine construction gains:

```dart
    installPackage: skillInstallService.installPackage,
```

Cubit default engine (line ~195 in `skill_cubit.dart`) gains:

```dart
             installPackage: _repo.install.installPackage,
```

- [ ] **Step 5: Run targeted tests**

Run: `cd client && flutter analyze && dart run tool/run_tests.dart test/services/skill test/cubits test/pages/skills`
Expected: analyze clean; all targeted tests PASS.

- [ ] **Step 6: Run the full suite once**

Run (background, do not use `flutter test`): `cd client && dart run tool/run_tests.dart`
Expected: full suite PASS. Follow with `dart run tool/test_status.dart --tail`.

- [ ] **Step 7: Commit**

```bash
git add client/lib/services/skill/skill_install_service.dart client/lib/app/bootstrap/catalog_wiring.dart client/lib/cubits/skill_cubit.dart client/test/services/skill/skill_install_service_test.dart
git commit -m "feat(skills): version-aware upgrades for package-backed skills"
```

---

## Manual Acceptance Checklist (after Task 8)

1. Launch the app, open Skills → Discovery; SkillHub results appear without a token (search `pdf`), each card shows the SkillHub label and a details link.
2. Install a SkillHub skill; it appears under Installed with source `<registryId>/<slug>` and survives an app restart.
3. With a newer version published, "Check updates" finds it and "Update" replaces files, keeping enabled state and install time.
4. Enter a valid token in Registries → SkillHub; restricted results become reachable. An invalid token produces the auth-required message.
5. Disable SkillHub; aggregated search stops including it. "Reset" restores the default URL and re-enables it.
