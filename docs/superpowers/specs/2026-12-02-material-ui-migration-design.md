# Material UI Package Migration

Date: 2026-12-02
Status: Approved for planning

## Problem

Flutter 3.50.1 deprecates the framework library imports:

- `package:flutter/material.dart` → `package:material_ui/material_ui.dart`
- `package:flutter/cupertino.dart` → `package:cupertino_ui/cupertino_ui.dart`

The Flutter SDK's own fix data records this as a `replacedBy` bulk fix after
v3.47.0. The app and its vendored packages still import the deprecated
libraries, so every analysis run reports the deprecation. The migration is purely
an import/library split; widget APIs are otherwise unchanged for the versions
pinned here.

Counts at the time of writing (files importing `package:flutter/material.dart`):

| Location | Files |
|----------|-------|
| `client/lib` | 584 |
| `client/test` | 406 |
| `client/packages/shared_ui` (submodule) | 203 |
| `client/packages/flutter_alacritty` (submodule) | 34 |
| `client/packages/re-editor` (submodule) | 6 (+1 cupertino; 7 more are example-only) |
| `client/packages/ai_message_ui` | 82 |
| `client/packages/tp_markdown` | 26 |
| `client/packages/teampilot-agents/*` | 12 across 7 agent packages |
| `client/packages/window_manager` | 7 |
| `client/packages/panes` | 6 |
| `client/packages/flutter_pty_new` (submodule) | 0 in scope (2 are example-only) |
| `client/packages/native_splash_screen` (submodule) | 0 in scope (1 is example-only) |

## Goals

1. Replace every in-scope deprecated material/cupertino import with the split
   package import.
2. Declare `material_ui` (and `cupertino_ui` for `re-editor`) as direct
   dependencies of every package that imports it.
3. Keep the change mechanical and reviewable: only import URIs and pubspec
   dependencies change; no widget/API rewrites unless the analyzer proves one is
   required.
4. Land submodule source changes on branches that can be merged later without
   pushing to public remotes now.
5. Leave analyzer output and the test suite green.

## Non-goals

- Migrating `example/` apps or `third_party/fastforge` examples/fixtures
  (~18 files). They are outside the app dependency graph and CI.
- Migrating `flutter/foundation.dart`, `flutter/widgets.dart`,
  `flutter/services.dart`, and the other libraries that remain in the SDK.
- Rewriting deprecated widget APIs unrelated to the library split.
- Pushing any submodule branch to its GitHub remote.
- Upgrading or repinning unrelated dependencies.

## Design

### Workspace

Work happens in a dedicated worktree:

- Branch/worktree: `worktree-material-ui-migration`
- Location: `.qoder/worktrees/material-ui-migration`
- Relevant submodules initialized inside the worktree: `shared_ui`,
  `flutter_alacritty`, `re-editor`, `flutter_pty_new`, `native_splash_screen`,
  `acpd`, `dartssh2`. The first three are migrated; the last four are
  initialized only because the root pubspec has path dependencies on them.
  `third_party/fastforge` is not needed and stays uninitialized.

Git 2.53 gives every linked worktree its own submodule clones under
`.git/worktrees/<wt>/modules/...`. Submodule commits therefore do not appear in
the main checkout's module directories automatically.

### Dependency changes

| Package | Added dependency |
|---------|------------------|
| `client` (root) | `material_ui: ^1.12.0` |
| `shared_ui` | `material_ui: ^1.12.0` |
| `ai_message_ui` | `material_ui: ^1.12.0` |
| `tp_markdown` | `material_ui: ^1.12.0` |
| `panes` | `material_ui: ^1.12.0` |
| `window_manager` | `material_ui: ^1.12.0` |
| `flutter_alacritty` | `material_ui: ^1.12.0` |
| `re-editor` | `material_ui: ^1.12.0`, `cupertino_ui: ^1.1.7` |
| 7 `teampilot-agent-*` packages | `material_ui: ^1.12.0` |

`flutter_pty_new` and `native_splash_screen` need no dependency change: their
only material imports are in their `example/` apps, which are out of scope. They
are still initialized in the worktree because the root pubspec has path
dependencies on them.

Existing lower-bound SDK constraints (`flutter: ">=2.12.0"` etc.) can stay:
pub only needs the active SDK to satisfy the dependency's constraint.

### Import rewrite

A one-off script (run from `/tmp`, not committed) replaces the two URIs in every
in-scope `.dart` file:

- `package:flutter/material.dart` → `package:material_ui/material_ui.dart`
- `package:flutter/cupertino.dart` → `package:cupertino_ui/cupertino_ui.dart`

Only the URI substring is replaced, so `show`/`hide` clauses and import
prefixes are preserved. `dart fix --apply` is not used because it would also
apply unrelated fixes across the package.

### Execution order

1. `flutter pub get` in the root and each package.
2. Rewrite imports in the root (`lib`, `test`).
3. Rewrite imports in regular packages.
4. Rewrite imports in submodule packages, on a `material-ui-migration` branch in
   each submodule.
5. Run `flutter analyze` in each package; fix any residual API differences
   manually.
6. Commit each submodule branch.
7. Transfer submodule commits into the main checkout's `.git/modules/...` with a
   local `git push <superproject>/.git/modules/<name> <branch>:<branch>` (no
   network). Update the superproject gitlinks.
8. Commit the superproject migration.

### Submodule integration

Because each linked-worktree submodule is an isolated clone, the commit must be
copied back for the superproject gitlink to be mergeable in the main checkout:

```
git -C <worktree>/client/packages/<name> \
  push /home/hhoa/git/hhoa/teampilot/.git/modules/client/packages/<name> \
  material-ui-migration:material-ui-migration
```

This is local-only; the user decides when to push to the GitHub remotes.

## Verification

- `grep -r "package:flutter/material.dart"` and
  `grep -r "package:flutter/cupertino.dart"` return zero matches in scope
  (excluding the non-goal directories).
- `flutter analyze` in the root and each touched package reports no new issues.
- The repo's fast analyzer loop passes: `flutter analyze` (root).
- The full suite passes once via `cd client && dart run tool/run_tests.dart`
  (run in the background, per repository test rules). This covers widget-level
  behavior; the analyzer is the evidence for the import split itself.

## Risks

- **API drift between `material_ui` and the SDK.** `material_ui` 1.12.0 may not
  re-export every symbol the SDK library did. The analyzer surfaces these; fixes
  are import adjustments (for example `CupertinoPageTransitionsBuilder` moving
  to the cupertino package). No broad rewrites are expected.
- **Submodule isolation.** Handled by the local transfer above. If the local
  push path is wrong, the superproject commit still exists in the worktree's
  module clone; the transfer can be repeated.
- **Package resolution under old SDK lower bounds.** If pub complains, raise the
  affected package's lower bound; do not upgrade unrelated dependencies.
- **Large mechanical diff.** The script only changes import URIs, keeping review
  focused; `git diff --stat` and the zero-match grep are the acceptance evidence.
