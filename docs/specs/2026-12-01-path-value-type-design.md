# Path Value Types Design

Date: 2026-12-01
Status: Proposed (design phase, v1)
Plan: `docs/plans/2026-12-01-path-value-type.md`

## Problem

The plan/apply pipeline addresses files with bare `String`s. Three consequences, all observed rather than hypothetical:

1. **The root's shape is a runtime assertion.** `ApplyPlan.workRoot` must be absolute and `ConfigOperation.path` must be relative, but both are `String`. `ApplyPathSandbox._validateRelative` spends 58 lines re-deriving those facts: empty, NUL, absolute, drive prefix, UNC prefix, dot segments, escape, Windows device names, mixed separators. Every one of those rules is a property of the *value*, checked at the only place that remembered to check.

2. **Containment has three implementations.** `WorkspaceTrustProvisioner._samePath` folds case when addressing is Windows; `ApplyPathSandbox._withinRoot` uses `p.Context.isWithin`; `LocalPlanApplier._isSuperseded` compares a `Set<String>` of journal paths. They agree today by inspection. A prefix-versus-segment bug (`C:\ab` "inside" `C:\a`) is one edit away in any of them.

3. **A path loses its plane the moment it becomes a `String`.** The `trust_root_invalid` incident was exactly this: a root spelled for one plane handed to a filesystem addressing another. Nothing in the type system objected; the failure surfaced as a trust mismatch two layers away.

The previous refactor introduced `PathAddressing` / `PathDialect` / `PathProjection` and removed the *inference* of a plane from string shape. It did not introduce a *value*: `PathProjection.spell(String) → String` takes and returns untyped strings, so the constraint is still enforced by an architecture guard test rather than the compiler.

## Decision

Introduce two value types and make them the only way a path enters the pipeline:

- **`RootedPath`** — an absolute path, structurally stored as `(addressing, root, segments)`. It knows which plane owns it. It carries **no dialect**.
- **`RelativePath`** — a validated name sequence with no root. It has no addressing and no separator semantics of its own.

Dialect (how a process spells a path) exists only at `RootedPath.render(dialect)`. Addressing (which plane owns the bytes) exists only in the value.

The two are deliberately not merged. See "Alternatives".

## Goals

- **G1** A non-absolute `workRoot` cannot be constructed.
- **G2** An operation path is relative by construction; `..`, absolute paths, drive letters and UNC prefixes are rejected when the value is built, not when it is applied.
- **G3** Containment, parent and "path relative to root" have exactly one implementation.
- **G4** No layer infers addressing from the shape of a string.
- **G5** The JSON shape of a plan is unchanged; only the value encoding inside it is normalized.

## Non-goals

- **No I/O on the values.** `RootedPath` has no `exists()`, `isDirectory()` or `delete()`. Metadata comes from `AgentFileStat` through `AgentFileSystem`. This is the specific thing `java.io.File` got wrong and NIO.2 undid: `File.exists()` swallows `IOException` and returns `false`, making "absent" and "unreadable" indistinguishable.
- **No typed port signatures in this change.** `AgentFileSystem` keeps taking `String` in owner spelling. See "Deferred".
- **No modelling of symlink targets.** A target may be relative or absolute, and the OS resolves it later; today it stays a `String`.
- **No change to the manifest staging model** (`ApplyEnsureDir` &c.), which is a cross-plane model with both planes explicit.

## Background: the two axes

| Axis | Answers | Declared by | Example |
|---|---|---|---|
| `PathAddressing` | how bytes are addressed on a volume | the filesystem that owns them | `windows`, `posix` |
| `PathDialect` | how a process spells a path | the shell/process receiving it | `windows`, `msys`, `wsl`, `posix` |

One NTFS volume is addressable as `C:\Users\me` (native), `/c/Users/me` (Git Bash / MSYS2) and `/mnt/c/Users/me` (WSL). A plan that carries only one of those facts cannot describe a Git Bash session. This proposal leaves that model intact and adds the missing value layer.

## Architecture

### Type surface

```dart
final class RootedPath {
  factory RootedPath.inPlane(String spelled, {required PathAddressing addressing});
  factory RootedPath.parse(String spelled,
      {required PathAddressing addressing, required PathDialect dialect});

  final PathAddressing addressing;
  final String root;            // 'C:\' | '\\server\share' | '/'
  final List<String> segments;  // empty means the root itself

  bool get isRoot;
  String get canonical;                           // owner spelling, lossless
  String render(PathDialect dialect);             // consumer spelling, may throw
  RootedPath child(RelativePath relative);
  RootedPath? get parent;
  bool contains(RootedPath other);
  RelativePath? relativeTo(RootedPath other);
}

final class RelativePath {
  factory RelativePath.parse(String spelled, {required PathAddressing addressing});
  final List<String> segments;   // never empty
  String get canonical;          // always '/'-joined
  RelativePath? get parent;
  RelativePath child(String name);
}
```

### The three rules

1. **In** — `RootedPath.inPlane` (JSON, owner spelling) or `RootedPath.parse(spelled, dialect:)` (a foreign process's spelling). `RelativePath.parse` for anything below a root.
2. **Out, losslessly** — `canonical`. The only string that may reach `AgentFileSystem`, which takes owner spelling.
3. **Out, for a process** — `render(dialect)`. The only string that may reach argv, an environment value, a hook command or config text.

`canonical` is total; `render` is partial and throws on a combination the plane cannot serve (a POSIX process against a Windows plane). Keeping that distinction explicit is what allows the port to keep taking `String` without losing safety.

### Why `child` joins by segment

`package:path`'s `join` does not normalize the *second* argument:

```
p.windows.join(r'C:\a', 'b/c')  ==  r'C:\a\b/c'
```

So `RootedPath.child` concatenates segment lists and spells the result with the plane's separator. `canonical` additionally must not assume the root ends in a separator: `p.windows.rootPrefix` returns `C:\` for a drive root but `\\server\share` for a UNC root.

### Invariants

| Value | Guaranteed | Enforced at |
|---|---|---|
| `RootedPath` | absolute, no `.`/`..`, no device path (`\\?\`), single separator style, non-empty | construction |
| `RelativePath` | non-empty, no root, no drive letter, no dot segment, no empty segment, no Windows device name, no backslash on a POSIX plane | construction |
| `ApplyPlan` | one rooted root + relative operations | compile time |
| containment | segment-wise, case folded per addressing | `RootedPath.contains` |

Rejecting a backslash on a POSIX plane is a deliberate narrowing: on POSIX `\` is a legal filename character, so a plan path containing one can only be a producer that spelled it for Windows. Failing loudly beats creating `docs\a.md` as a single filename.

### Error model

`PathFormatException` is thrown while a *value* is built — before any I/O — because a malformed path is a producer bug. `PlanApplyException` remains the apply-time vocabulary (`invalid_work_root`, `path_escape`, …). The apply layer converts the former into `invalid_path` where it must preserve an existing code.

## Deleted by this change

| Symbol | Lines | Replaced by |
|---|---|---|
| `ApplyPathSandbox._validateRelative` | ~58 | `RelativePath.parse` |
| `ApplyPathSandbox._validateExternalSource` (absolute branch) | ~8 | `RootedPath.inPlane` |
| `WorkspaceTrustProvisioner._samePath` + case plumbing | ~20 | `RootedPath` equality |
| `LocalPlanApplier._isSuperseded` path set | ~10 | `RootedPath.contains` |
| `_context.isAbsolute(plan.workRoot)` | 6 | type |

## Failure modes closed

| Failure | Before | After |
|---|---|---|
| root spelled for the wrong plane | runtime `trust_root_invalid` two layers away | `PathFormatException` at decode |
| relative `workRoot` | runtime `invalid_work_root` | cannot be constructed |
| absolute operation path | runtime `invalid_path` | `RelativePath.parse` throws |
| `..` escape | runtime `path_escape` after preflight | parse throws |
| `C:\ab` counted as inside `C:\a` | depends on implementation | segment comparison |
| case-fold divergence between three checks | inspection | one `_fold` |

## Alternatives considered

**A. One merged `Path` with `isAbsolute()` (java.nio.file.Path).** Rejected. It is the closest precedent and it does work — because a JVM has exactly one default `FileSystem` that always matches the host OS, so `toString()` has one answer and `toAbsolutePath()` can fall back to the process CWD. We have no default filesystem: one process holds a Windows volume, a WSL distro, a remote POSIX plane and an in-memory staging manifest. Merging also makes `resolve`, `relativeTo`, `contains`, `parent` partial functions that must each handle the relative case, and reintroduces exactly the `isAbsolute` assertion the sandbox has today.

**B. Introduce `File` alongside `Path` (java.io.File).** Rejected. `File` is the design NIO.2 replaced: value + I/O + implicit default filesystem in one object. We already have the operations half (`AgentFileSystem`) and the metadata half (`AgentFileStat`); a `File` would be a second surface for both, which is the duplication this refactor deleted last week (`AgentFilesystemAdapter`, `_PlanFileSystem`).

**C. Hadoop's `Path` (URI + scheme).** Rejected as a precedent: the scheme carries the plane, but the *dialect* still falls back to `Shell.WINDOWS`, a process-global. That is the failure shape we removed.

**D. Typed ports now.** Deferred, not rejected. See below.

## Deferred

1. **`AgentFileSystem` taking `RootedPath`.** The follow-up added the check the typing was for: `ApplyPathSandbox.initialize` rejects a plan whose `workRoot.addressing` differs from the filesystem it is applied through (`plane_mismatch`). Retyping the port itself stays deferred — every call site holds a `String` produced by app code, not by a plan, and the change touches ~302 files across 30 service directories. The port takes `canonical`, which is lossless.

Closed by `docs/plans/2026-12-01-path-followups.md`:

- `SymlinkPath.target` is a `SymlinkTarget` value (relative or absolute); the sandbox no longer classifies a link body at apply time.
- The staging manifest plan carries `RootedPath` / `RelativePath` / `SymlinkTarget`, and `_WorkPathProjector` brands source and work paths.
- `useWslPaths` is a `PathDialect` through the launch chain and the agent login environments; `PathProjection.spell` is the only conversion.

## Compatibility

`applyPlanProtocolVersion` is 4 (2 → 3 in the base change, 3 → 4 when `SymlinkTarget` made stored link bodies canonical). The staging plan's own `applyPlanProtocolVersion` is 2. `workRoot` serializes as `canonical`; relative paths serialize `/`-joined. Every stored digest changes, which is intentional: an old helper rejects an unknown version with `unsupported_version` rather than misapplying it.

## Testing

- **Unit matrix** (`test/path_value_test.dart`, already green): both planes, drive and UNC roots, separator normalization, case folding per plane, segment-based containment, `relativeTo` on equal/ancestor/unrelated paths, `child` construction, dialect render and parse round-trip, rejection of empty/absolute/`..`/drive-relative/device paths.
- **Per-phase**: each plan task names the package test target that must stay green.
- **Guard** (`client/test/architecture/path_convention_guard_test.dart`): no `String` path fields in contracts outside the port; no `spell(` outside `path_value.dart`/`path_convention.dart`; no `isAbsolute` in runtime.

## Open questions

- Should `render` throw or return a `Result` for an unrepresentable dialect? Today: throw (`ArgumentError`). Callers that must not crash (logging) should use `canonical`.
- Is `canonical` (backslash on Windows) the right JSON encoding, or should JSON always use `/` for diff-friendliness? Today: `canonical` for `RootedPath`, `/` for `RelativePath` — inconsistent, deliberately, because a root is already a single plane's spelling while a relative path is plane-free.
