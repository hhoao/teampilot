# Path value types — follow-ups (the four deferred items)

**Spec:** `docs/specs/2026-12-01-path-value-type-design.md` § "Deferred", `docs/ARCHITECTURE.md` § "Paths: addressing vs dialect".

**Status of the base:** `main` @ `0f64f81ec`. contracts 137 tests, runtime 233, api 366, client 0 errors, client targeted suites 602 pass / 7 known Windows-environment failures.

This plan closes the four items the previous plan explicitly deferred. Three are closed in full; the fourth is closed to the extent that is genuinely worth its cost — see Item 1 for the measurement and the reasoning.

---

## Item 1 — Typed port signatures (scoped)

**Decision: do not retype `AgentFileSystem`. Add the plane check the typing was for.**

The deferred item claimed retyping lets each backend `assertAddressing` once, so plane mismatch becomes a port-level check. That goal is real, but the port cannot be the place to achieve it:

- `AgentFileSystem` is a *single-plane* object. Every method it exposes is addressed to that one plane; there is no second plane it could confuse.
- The only object that can arrive spelled for the wrong plane is an `ApplyPlan`, and it already carries `PathAddressing` on `workRoot`. The mismatch is detectable exactly once, at plan entry.
- Retyping costs ~302 files (151 under `client/lib`, 107 under `teampilot-agents/*/lib`) across 30 service directories. Every one of those call sites currently holds a `String` produced by app code (UI, config, plugin install), not by a plan, so the type would buy nothing there.

**Task 1.1 — Assert the plane at plan entry**

`client/packages/teampilot-agent-runtime/lib/src/apply_path_sandbox.dart`, in `initialize()` before touching the filesystem:

```dart
if (plan.workRoot.addressing != _addressing) {
  throw PlanApplyException(
    'Plan was built for ${plan.workRoot.addressing.name} but the filesystem '
    'addresses ${_addressing.name}',
    code: 'plane_mismatch',
  );
}
```

Without it, a Windows plan applied through a POSIX filesystem does not fail cleanly: `_inPlane` throws `PathFormatException` out of `validatePlan`, or — for paths that happen to parse on both planes — silently writes somewhere else.

**Task 1.2 — Test it**

`client/packages/teampilot-agent-runtime/test/apply_path_sandbox_test.dart`: a Windows plan through a POSIX filesystem throws `PlanApplyException` with `code == 'plane_mismatch'`.

**Task 1.3 — Record the deferral honestly**

`docs/specs/2026-12-01-path-value-type-design.md` § Deferred: replace the "typed ports" bullet with what was done (plane check, why the port is the wrong place) and what remains (typing the port is a repo-wide change: 302 files, separate branch).

---

## Item 2 — `SymlinkPath.target` becomes a value

A symlink body is *content the OS resolves later*: relative to the link's own directory, or absolute. One `String` cannot say which, so today the sandbox re-guesses it by trying `RelativePath.parse` and falling back to absolute.

**Task 2.1 — `sealed SymlinkTarget` in contracts**

New file `client/packages/teampilot-agent-contracts/lib/src/symlink_target.dart`:

```dart
sealed class SymlinkTarget {
  const SymlinkTarget();

  /// Parses a link body. Relative wins when both readings are possible.
  factory SymlinkTarget.parse(String spelled, {required PathAddressing addressing});

  String get canonical;
}

final class RelativeSymlinkTarget extends SymlinkTarget {
  const RelativeSymlinkTarget(this.value);
  /// Relative to the directory containing the link — not to the workRoot.
  final RelativePath value;
  String get canonical => value.canonical;
}

final class AbsoluteSymlinkTarget extends SymlinkTarget {
  const AbsoluteSymlinkTarget(this.value);
  final RootedPath value;
  String get canonical => value.canonical;
}
```

`parse` tries `RelativePath.parse` and falls back to `RootedPath.inPlane`; if neither holds it throws `PathFormatException`. Export it from the contracts barrel.

**Task 2.2 — Use it**

- `config_operation.dart`: `SymlinkPath.target` → `SymlinkTarget`; codec emits `target.canonical`, decodes with `SymlinkTarget.parse(..., addressing: addressing)`.
- `apply_path_sandbox.dart`: `_validateSymlinkTarget(SymlinkTarget)` keeps only the absolute case (`_validateExternalSource`) — the relative/absolute split is now the type's job. Delete the try/fallback.
- `plan_interpreter.dart`: `createSymlink(target: target.canonical, ...)`.
- `manifest_remote_plan.dart`: forward the staging target (Item 3 types it too).
- Tests: `apply_plan_test.dart`, `apply_plan_helper_test.dart`, `manifest_executor_ssh_test.dart`.

**Task 2.3 — Protocol 3 → 4**

`applyPlanProtocolVersion` becomes `4`. The JSON *shape* is unchanged, but a link body is now emitted in canonical form (`C:/x` → `C:\x`), so a stored digest can differ. A version bump is how this repo already says "stored plans must be rebuilt"; version mismatch is rejected as `unsupported_version`, never silently mis-applied.

---

## Item 3 — Manifest staging model gets the same values

`client/lib/services/chat/launch/staging/manifest/apply_plan.dart` is a second plan model: a staging description executed on the work machine. Its paths are absolute on that machine and were left as `String`s, with `assertApplyPath` re-implementing (NUL, `..`, containment) what `RootedPath` now guarantees.

**Task 3.1 — Type the staging model**

- `ApplyPlan.workRoot` → `RootedPath`; staging `applyPlanProtocolVersion` 1 → 2.
- `ApplyEnsureDir` / `ApplyRemove` / `ApplyWriteInline` / `ApplyWriteBlob` `.path`, `ApplyRename.from/.to`, `ApplyCopyFile.source/.destination`, `ApplyCopyTree.source/.destination`, `ApplyTree.dest`, `ApplySymlink.linkPath` → `RootedPath`.
- `ApplyTreeEntry.rel` → `RelativePath`.
- `ApplySymlink.target` → `SymlinkTarget`.
- `assertApplyPath({required RootedPath path, required RootedPath workRoot})`: containment is `workRoot.contains(path)`, the CLI-runtime-home exception is `isCliRuntimeHomePath(path)` reading `path.segments`. Delete the NUL and `..` checks.
- `toJson` emits `.canonical`.

**Task 3.2 — Two-plane brand in the projector**

`work_path_projector.dart` holds `sourceFs` (home plane) and `workFs` (work plane). Both are usually the same `PathAddressing`, so `RootedPath.addressing` cannot stop the two roots being swapped — only `_project`'s body can. Make the swap a compile error with two local newtypes in that file:

```dart
final class SourcePath { const SourcePath(this.value); final RootedPath value; }
final class WorkPath   { const WorkPath(this.value);   final RootedPath value; }
```

`SourcePlane.home(SourcePath)` produces `WorkPath`; nothing else can. Keep both private to the staging/manifest directory — this is not a general-purpose type.

**Task 3.3 — Consumers**

- `work_plane_applier.dart`: `RootedPath workRoot`, `plan.workRoot == _workRoot`, drop `pathContext.normalize`.
- `manifest_remote_plan.dart`: staging values → contracts values; `_relative(workRoot, path)` becomes `workRoot.relativeTo(path)` and a `null` result is the "outside workRoot" error.
- `launch_manifest.dart`, `manifest_filesystem.dart`, `work_plane_paths.dart`, `work_plane_script_runner.dart` as the types require.
- Tests: `test/services/chat/launch/apply_plan_test.dart`, `work_path_projector_test.dart`, `manifest_executor_ssh_test.dart`.

---

## Item 4 — `useWslPaths` becomes `PathDialect`

Spawn argv routes through a boolean that only distinguishes "convert to `/mnt/c/...`" from "do nothing". It cannot express the third case this repo already supports: Git Bash on Windows, which needs `/c/...` (`PathDialect.msys`).

**Task 4.1 — Carry the dialect**

- `client/lib/models/workspace_shell_launch_plan.dart`: `bool useWslPaths` → `PathDialect dialect`.
- `client/lib/services/run/run_target_resolver.dart`: same; `resolved.kind == RuntimeKind.wsl` → `PathDialect.wsl`.
- `client/lib/services/terminal/terminal_session.dart`, `workspace_shell_connector.dart`,
  `client/lib/services/ai_generation/headless_ai_service.dart`: forward the dialect.

**Task 4.2 — Spell through the one implementation**

- `client/lib/services/chat/launch/connect/launch_command_builder.dart`: `normalizePathForCli(path, {required PathDialect dialect})` delegates to `PathProjection.spell(path, addressing: <target addressing>, dialect: dialect)`. `normalizeEnvironmentForCli` follows.
- `client/packages/teampilot-agent-api/lib/src/launch/cli_launch_context.dart`: replace the `useWslPaths` parameter with `dialect`; keep the delegation to `PathProjection` (no second conversion implementation).
- Every `useWslPaths: false` becomes the target's dialect (`windows` for a native Windows target, `posix` for a POSIX one) — the behaviour is identical because `spell` is the identity for a matching dialect.
- `AgentCredentialHost.cliPathDialect` replaces `usePosixCliPaths`; the Claude/Codex/Cursor `loginEnvironment` and `CursorLaunchEnvironment.forMixed` take a `PathDialect`, so a login environment uses the same dialect as the launch instead of a second boolean.

**Task 4.3 — Tests**

`client/test/services/chat/launch/*`, `client/test/services/run/*`, `client/test/services/terminal/*`: assert `/c/...` for `msys` and `/mnt/c/...` for `wsl`, and that a Windows target keeps `C:\...`.

---

## Verification (each item, in this order)

```
cd client/packages/teampilot-agent-contracts && dart analyze && dart test
cd client/packages/teampilot-agent-runtime  && dart analyze && dart test
cd client/packages/teampilot-agent-api      && flutter analyze && flutter test
cd client && flutter analyze   # 0 errors
cd client && flutter test test/app/agent_runtime test/services/chat/launch \
    test/services/resource test/services/io test/architecture test/utils/workspace \
    test/services/run test/services/terminal
```

Known-failing on this machine and expected to stay that way: `composition_test`, `event_storage_adapter_test`, `host_adapters_test`, `local_execution_test` (×2), `runtime_event_journal_test`, `cross_machine_manifest_paths_test`. Each was reproduced on the base commit; do not "fix" them by weakening assertions.

Guard: `client/test/architecture/path_convention_guard_test.dart` must keep passing and gains one rule — the staging model may not reintroduce `String` path fields.
