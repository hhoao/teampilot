# Path Value Types — RootedPath / RelativePath Refactor

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax. Each task ends green; do not start a task while the tree is red.

**Goal:** Replace untyped `String` paths in the plan/apply/trust pipeline with two value types — `RootedPath` (absolute, bound to a `PathAddressing`) and `RelativePath` (validated name sequence) — so that a path spelled for the wrong plane, a `..` escape, a drive-rooted operation path and a non-absolute `workRoot` all become compile-time or construction-time failures instead of runtime ones.

**Architecture:** A path value carries *addressing* (which plane owns the bytes) but never *dialect* (how a process spells it). Dialect appears only in `RootedPath.render(dialect)`; addressing appears only in `RootedPath.inPlane(...)` / `RootedPath.parse(spelled, dialect:, addressing:)`. `RelativePath` is a plane-free name sequence: it has no root, no separator semantics, and is only meaningful once resolved against a `RootedPath`. The two types are deliberately separate — merging them reintroduces `isAbsolute()`-as-discriminator, which is exactly what `ApplyPathSandbox._validateRelative` does today.

**Spec:** `docs/specs/2026-12-01-path-value-type-design.md` — this plan implements its "Architecture", "Deleted by this change" and "Deferred" sections. `docs/ARCHITECTURE.md` § "Paths: addressing vs dialect" gets a "Values" subsection in Task 20.

**Branch:** `refactor/path-value-type` (already created off `main` @ `c263178c1`).

**Why a branch and not a `git worktree`:** nine submodules are dirty (`dartssh2`, `flutter_alacritty` carry untracked prebuilt binaries). A fresh worktree would neither inherit those artifacts nor resolve its submodules without a network `submodule update`, which makes `flutter analyze` unverifiable — the one thing this refactor must keep green. Isolation is provided by the branch instead.

---

## Status

- [x] **Phase 0 (done):** `client/packages/teampilot-agent-contracts/lib/src/path_value.dart` + `test/path_value_test.dart`, exported from `teampilot_agent_contracts.dart`. 32 tests green, `dart analyze` clean.
- [ ] Phases 1–4 below.

## Global Constraints

- **No behavior change in apply semantics.** The same plans must produce byte-identical files, journals and digests for the same inputs; only the in-memory representation changes. Digest changes are allowed *only* because of the protocol bump in Task 3, and must be uniform (everything re-serializes to `canonical`).
- **Serialization stays string-based.** `RootedPath` marshals as `canonical`; `RelativePath` marshals as its `/`-joined `canonical`. JSON is unchanged in shape.
- **Addressing is never inferred from a string.** The only sources are `AgentFileSystem.addressing`, `Platform.isWindows` inside `IoFileSystem`, or an explicit constructor parameter. `path_convention_guard_test` enforces this (Task 19).
- **Do not change `AgentFileSystem`'s signatures in this plan.** The port keeps `String canonical` (lossless) — see "Deferred" §. Typed ports are a separate, independently reviewable change.
- **Symlink targets stay `String`.** A link target is content the OS resolves later, and may legitimately be relative *or* absolute; modelling it needs a `sealed SymlinkTarget`, which is not worth doing here. `LinkDirectory.target` *is* relative-only today, so it becomes `RelativePath`.
- **Style:** existing repo conventions — 2-space indent, `///` doc comments explaining *why*, `dart format` before commit.

## File Structure

```
client/packages/teampilot-agent-contracts
  lib/src/path_value.dart                     [Phase 0, done] value types
  lib/src/config_operation.dart               [Task 1,2] typed fields
  lib/src/apply_plan.dart                     [Task 3,4] typed workRoot + codec
  lib/src/session/session_pipeline.dart       [Task 5] typed merge
client/packages/teampilot-agent-runtime
  lib/src/apply_path_sandbox.dart             [Task 6,7] typed resolve
  lib/src/plan_interpreter.dart               [Task 8] typed operations
  lib/src/local_plan_applier.dart             [Task 9] typed supersede check
  lib/src/workspace_trust_provisioner.dart    [Task 10] delete _samePath
  lib/src/security_plan_builder.dart          [Task 11] typed workRoot
  lib/src/config_plan_builder.dart            [Task 11] typed workRoot
  lib/src/launch/tui_launch_plan.dart         [Task 11] typed workRoot
  bin/apply_plan_helper.dart                  [Task 12] typed decode + root check
  lib/src/remote_plan_applier.dart            [Task 13] canonical root identity
client/packages/teampilot-agent-api
  lib/src/resource/agent_config_plan.dart     [Task 14] typed builder
client/lib/services
  agent_runtime/headless_launch_plan.dart     [Task 15]
  agent_runtime/acp_launch_plan.dart          [Task 15]
  resource/config_plan_applier.dart           [Task 16]
  chat/launch/staging/manifest/manifest_remote_plan.dart [Task 17]
  chat/launch/staging/manifest/ssh_remote_plan_endpoint.dart [Task 18]
client/test/architecture/path_convention_guard_test.dart [Task 19]
docs/ARCHITECTURE.md                          [Task 20]
```

---

## Phase 1 — contracts

### Task 1: `ConfigOperation` carries relative paths

- Files: `client/packages/teampilot-agent-contracts/lib/src/config_operation.dart`
- Change: `final String path` → `final RelativePath path` in `WriteJson`, `MergeJson`, `WriteToml`, `MergeToml`, `WriteText`, `WriteBytes`, `LinkDirectory`, `MaterializeDirectory`, `EnsureDirectory`, `SymlinkPath`, `CopyFile`, `CopyDirectory`, `RemovePath`, `WriteScript`. `RenamePath.from`/`.to` → `RelativePath`. `LinkDirectory.target` → `RelativePath`. Leave `SymlinkPath.target` and the three `source` fields for Task 2.
- Also: update each `props` list (Equatable already handles it) and add one doc line on `ConfigOperation`: "every operation path is relative to `ApplyPlan.workRoot`; the type says so."
- Verify: `cd client/packages/teampilot-agent-contracts && dart analyze` — errors are expected **only** in `apply_plan.dart` and downstream packages. No error inside `config_operation.dart`.

### Task 2: external sources are rooted

- Files: `config_operation.dart`
- Change: `MaterializeDirectory.source`, `CopyFile.source`, `CopyDirectory.source` → `RootedPath`.
- Why: these live outside `workRoot` by design, so they are absolute by definition — the type removes `_validateExternalSource`'s `isAbsolute` branch (Task 7).
- Verify: `dart analyze` — no errors inside `config_operation.dart`.

### Task 3: `ApplyPlan.workRoot` is rooted, protocol bumps to 3

- Files: `lib/src/apply_plan.dart`
- Change:
  - `const applyPlanProtocolVersion = 3;`
  - `final RootedPath workRoot;`
  - `_payload(...)`: emit `'workRoot': workRoot.canonical`
  - class doc: "workRoot is absolute by construction; the interpreter still asks the filesystem for its addressing, because a plan produced for one plane must not be applied through another."
- Verify: `dart analyze lib` — remaining errors listed in Task 4.

### Task 4: codec parses values with an explicit addressing

- Files: `lib/src/apply_plan.dart`
- Change `PlanCanonicalCodec.decode`:
  ```dart
  static ApplyPlan decode(String source, {required PathAddressing addressing}) {
    ...
    workRoot: RootedPath.inPlane(json['workRoot'] as String, addressing: addressing),
    operations: [
      for (final raw in json['operations'] as List<Object?>)
        ConfigOperationCodec.fromJson(raw as Map<String, Object?>, addressing: addressing),
    ],
  ```
  `ConfigOperationCodec.fromJson` gains `{required PathAddressing addressing}` and maps:
  `'path'` → `RelativePath.parse(..., addressing: addressing)`;
  `'source'` → `RootedPath.inPlane(..., addressing: addressing)`;
  `'target'` → `RelativePath.parse` for `LinkDirectory`, raw `String` for `SymlinkPath`.
  `toJson` emits `.canonical` for both types.
- Verify: update `test/apply_plan_test.dart` first (RED: it will not compile against the new `decode`), then `dart test test/apply_plan_test.dart` green.

### Task 5: session pipeline merge compares values

- Files: `lib/src/session/session_pipeline.dart`
- Change: the "same root" guard becomes `if (base.workRoot != home.workRoot)`; keep the version check.
- Verify: `dart test test/session_pipeline_cases.dart test/session_contracts_test.dart`.

---

## Phase 2 — runtime

### Task 6: sandbox initialises from the value

- Files: `client/packages/teampilot-agent-runtime/lib/src/apply_path_sandbox.dart`
- Change `initialize()`:
  ```dart
  final root = await fileSystem.canonicalPath(plan.workRoot.canonical);
  ...
  _root = RootedPath.inPlane(root, addressing: _addressing);
  ```
  Delete the `if (!_context.isAbsolute(plan.workRoot))` block — a non-absolute root can no longer be constructed.
- Verify: `dart analyze lib`; `dart test test/apply_path_sandbox_test.dart`.

### Task 7: sandbox resolves typed paths

- Files: same
- Change:
  - `Future<RootedPath> resolve(RelativePath path)` → join via `_root!.child(path)`, canonicalise, `if (!_root!.contains(canonical)) throw path_escape`.
  - `resolveNode`, `parent`, `linkTarget` take/return the typed values; `linkTarget` renders with `_context` only for the relative link body.
  - Delete `_validateRelative` entirely (every rule it enforced — empty, NUL, absolute, drive, UNC, dot segments, device names, mixed separators — now lives in `RelativePath.parse`).
  - `_validateExternalSource` keeps only the rules the type cannot express: reject UNC when `_addressing == windows` (remote materialize over UNC is unsupported).
  - `operationPath` returns `RelativePath?`; `operationPaths` returns `Iterable<RelativePath>`.
- Verify: `dart test test/apply_path_sandbox_test.dart test/plan_interpreter_test.dart` — the `'Operation path must be relative'` case moves to `path_value_test.dart` (already covered).

### Task 8: interpreter works in values, journals in strings

- Files: `lib/src/plan_interpreter.dart`
- Change: `_bytes`, `_digestOf`, `_requireBytes`, `_write`, `_readJson`, `_readToml` take `RootedPath`; journal entries keep `String` but store `.canonical`; journal *reads* rebuild with `RootedPath.inPlane`.
- Verify: `dart test test/plan_interpreter_test.dart`.

### Task 9: supersede check uses containment, not string sets

- Files: `lib/src/local_plan_applier.dart`
- Change: `_isSuperseded` compares `RootedPath`s — a journal entry supersedes an operation when `entryPath.contains(operationPath)`. Delete the string `Set.contains` path set.
- Verify: `dart test` in `teampilot-agent-runtime`.

### Task 10: trust provisioner drops `_samePath`

- Files: `lib/src/workspace_trust_provisioner.dart`
- Change: filter with `precondition.path != codec.relativePath`; delete `_samePath` and its `p`/`caseInsensitive` plumbing (case folding now lives in `RootedPath`/`RelativePath` equality).
- Verify: `dart test test/security_plan_builder_test.dart`; `grep -rn "_samePath" client` returns nothing.

### Task 11: builders produce rooted work roots

- Files: `security_plan_builder.dart`, `config_plan_builder.dart`, `launch/tui_launch_plan.dart`
- Change: `workRoot: RootedPath.inPlane(<existing string>, addressing: addressing)`; operation paths go through `RelativePath.parse(spelled, addressing: addressing)`. `base.workRoot != trust.workRoot` comparison stays (now a value compare).
- Verify: `dart test test/launch_planner_test.dart test/launch/tui_launch_plan_test.dart test/security_plan_builder_test.dart`.

### Task 12: apply helper

- Files: `bin/apply_plan_helper.dart`
- Change: `_decodeRequest` calls `PlanCanonicalCodec.decode(payload, addressing: Platform.isWindows ? PathAddressing.windows : PathAddressing.posix)`; the root identity check becomes
  ```dart
  final expected = RootedPath.inPlane(options.root, addressing: fileSystem.addressing);
  if (expected.canonical != request.rootIdentity || !expected.contains(request.plan.workRoot)) throw ... root_mismatch
  ```
  and drop the `p.normalize(p.absolute(...))` string comparison.
- Verify: `dart test test/apply_plan_helper_test.dart`.

### Task 13: remote applier root identity

- Files: `lib/src/remote_plan_applier.dart`
- Change: `rootIdentity: plan.workRoot.canonical`.
- Verify: `dart test test/remote_plan_applier_test.dart`.

---

## Phase 3 — client & api

### Task 14: `AgentConfigPlanBuilder`

- Files: `client/packages/teampilot-agent-api/lib/src/resource/agent_config_plan.dart`
- Change: `_relative(String)` → `RelativePath` via `RootedPath.inPlane(workRoot, addressing:).relativeTo(child.path)`; keep a single `RootedPath workRoot` field. Delete the `_context.isAbsolute(this.workRoot)` constructor check.
- Verify: `cd client/packages/teampilot-agent-api && flutter test` (or `dart test` if the package is Flutter-free) for `resource/`.

### Task 15: launch plan builders

- Files: `client/lib/services/agent_runtime/headless_launch_plan.dart`, `acp_launch_plan.dart`, `local_execution.dart`
- Change: wrap the existing `workRoot`/`relativePath` strings with `RootedPath.inPlane` / `RelativePath.parse`, using `fileSystem.addressing` already in scope.
- Verify: `cd client && flutter test test/app/agent_runtime/`.

### Task 16: config plan applier

- Files: `client/lib/services/resource/config_plan_applier.dart`
- Verify: `flutter test test/services/resource/config_plan_applier_test.dart`.

### Task 17: manifest → contracts conversion

- Files: `client/lib/services/chat/launch/staging/manifest/manifest_remote_plan.dart`
- Change: replace `p.posix.normalize(path) != p.posix.normalize(plan.workRoot)` and `p.posix.relative(path, from: plan.workRoot)` with `RootedPath.inPlane(..., addressing: PathAddressing.posix)` + `.relativeTo`; the "outside workRoot" `StateError` becomes a `null` check on `relativeTo`.
- Verify: `flutter test test/services/chat/launch/ssh_remote_plan_endpoint_test.dart test/services/chat/launch/manifest_executor_ssh_test.dart`.

### Task 18: SSH remote plan endpoint

- Files: `client/lib/services/chat/launch/staging/manifest/ssh_remote_plan_endpoint.dart`
- Change: `PlanCanonicalCodec.decode(payload, addressing: PathAddressing.posix)` — the endpoint only ever serves a POSIX plane; document that.
- Verify: as Task 17.

---

## Phase 4 — guard, docs, verification

### Task 19: extend the architecture guard

- Files: `client/test/architecture/path_convention_guard_test.dart`
- Add rules:
  - no `final String <name>` field whose name is `path`/`from`/`to`/`workRoot`/`source` inside `teampilot-agent-contracts/lib/src/` outside `apply_ports.dart` and `plan_file_ops.dart`;
  - no `spell(` call outside `path_value.dart` and `path_convention.dart`;
  - no `_context.isAbsolute(` / `p.Context(...).isAbsolute(` in `teampilot-agent-runtime/lib/`.
- Verify: `flutter test test/architecture/path_convention_guard_test.dart`.

### Task 20: document the model

- Files: `docs/ARCHITECTURE.md`
- Add to § "Paths: addressing vs dialect": a "Values" subsection with the `RootedPath` / `RelativePath` split, the three rules (`parse` in, `render` out for dialect, `canonical` for I/O), and the sentence "a plan has one rooted path and many relative ones; the types are what keep that true."
- Verify: prose review.

### Task 21: full verification

- Commands, in order, each must be clean:
  ```
  cd client/packages/teampilot-agent-contracts && dart analyze && dart test
  cd client/packages/teampilot-agent-runtime  && dart analyze && dart test
  cd client/packages/teampilot-agent-api      && dart analyze
  cd client                                   && flutter analyze
  cd client && flutter test test/app/agent_runtime test/services/chat/launch \
      test/services/resource test/services/io test/architecture test/utils/workspace
  ```
- Pre-existing failures to ignore (environment, fail on `main` too): `composition_test`, `event_storage_adapter_test`, `host_adapters_test`, `local_execution_test` (×2) — they shell out to `dart` with POSIX paths on Windows.

---

## Deferred (explicitly out of scope)

1. **Typed port signatures.** `AgentFileSystem` keeps `String` (owner spelling). Making it take `RootedPath` would let each backend `assertAddressing` once, turning plane mismatch into a single port-level check — but it forces every fake in nine agent packages to construct paths. Revisit after this lands; do not sneak it in.
2. **`SymlinkPath.target`.** Needs a `sealed SymlinkTarget { RelativePath inner; RootedPath external; }`. Today's `String` is the only remaining untyped path in an operation.
3. **Manifest staging model.** `client/lib/services/chat/launch/staging/manifest/apply_plan.dart` (`ApplyEnsureDir` &c.) stays string-based: it is a cross-plane staging model where both planes are explicit, and it is converted at the boundary in Task 17.
4. **`useWslPaths`.** Spawn argv still routes through a boolean in the run/target chain; replacing it with `PathDialect` is a separate change.

## Risks

- **Digest churn.** Relative paths now serialize `/`-joined and `workRoot` as `canonical`; every pre-existing plan digest changes. Protocol version 3 makes that explicit, and no stored plan survives a version mismatch by design (`unsupported_version`), so there is no silent mis-apply.
- **Helpers on Windows.** `RootedPath.inPlane` rejects a POSIX-spelled root on a Windows plane — this is the intended fail-fast, but `apply_plan_helper` error messages must name the addressing to stay debuggable (Task 12).
- **Invisible call sites.** `operationPath`'s switch is exhaustive over a `sealed` hierarchy, so a new operation cannot be added without being handled — keep it exhaustive.
