# Material UI Package Migration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace deprecated `package:flutter/material.dart` and `package:flutter/cupertino.dart` imports with `package:material_ui/material_ui.dart` and `package:cupertino_ui/cupertino_ui.dart` across the app, in-repo packages, and three submodules, without changing behavior.

**Architecture:** Mechanical import-URI rewrite (one small script) plus a direct dependency declaration in each owning pubspec. No widget/API rewrites unless `flutter analyze` proves one is required. Submodule changes land on a `material-ui-migration` branch in each submodule and are copied into the main checkout's `.git/modules/...` with a local push, so the superproject gitlink is mergeable without touching the network.

**Tech Stack:** Flutter 3.50.1 / Dart 3.14, `material_ui` 1.12.0, `cupertino_ui` 1.1.7, git 2.53 linked worktree with isolated submodule clones.

## Global Constraints

- Work only inside the worktree `/home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration` (branch `worktree-material-ui-migration`).
- Never run `flutter test` directly. The full suite is `cd client && dart run tool/run_tests.dart`; monitor with `dart run tool/test_status.dart`.
- Do not modify `example/` directories or `third_party/fastforge` examples/fixtures. They are out of scope.
- Do not push any branch to a public GitHub remote.
- Dependency versions: `material_ui: ^1.12.0`; `cupertino_ui: ^1.1.7`.
- Only change import URIs and pubspec dependency declarations, plus the minimal symbol/import fixes the analyzer requires.
- Use explicit `git add` paths. Never `git add -A` / `git add .`.
- **Cross-package ordering:** the root migrates first, so until the producing packages and submodules are migrated (Tasks 2–7), any migrated consumer that passes Material types to/from a still-unmigrated in-repo package will report cross-package type-identity errors (`argument_type_not_assignable`, `undefined_getter`, …). Treat those as expected transient state: do not edit consumer code to work around them, and do not treat them as task failures. The authoritative clean-analyzer gate is Task 8 Step 2.
- **Third-party producer boundary:** `google_fonts` and `flex_color_scheme` must be upgraded to their 9.x majors (each depends on `material_ui`), and `cupertino_ui: ^1.1.7` is a direct root dependency for the cupertino localizations delegate. `extended_text_field` 17.x still ships SDK `flutter/material` types, so its single call site (`client/lib/widgets/compose/compose_trigger_field.dart`) keeps a prefixed legacy import plus `MaterialUiCompatibilityBridge` — the interop `material_ui` documents for unmigrated dependencies. That boundary file is the only permitted old-import match in the Task 8 Step 1 grep.

## Scope Map

| Owner | In-scope dirs | Files |
|-------|---------------|-------|
| `client` (superproject) | `lib`, `test` | 584 + 406 |
| `ai_message_ui` | `lib`, `test` | 36 + 46 |
| `tp_markdown` | `lib`, `test` | 11 + 15 |
| `panes` | `lib`, `test` | 5 + 1 |
| `window_manager` | `lib` | 7 |
| `teampilot-agent-*` (7 pkgs) | `lib`, `test` | 11 + 1 |
| `shared_ui` (submodule) | `lib`, `test` | 141 + 62 |
| `flutter_alacritty` (submodule) | `lib`, `test` | 9 + 25 |
| `re-editor` (submodule) | `lib`, `test` | 6 material + 1 cupertino |

Excluded: `re-editor/example` (7), `flutter_pty_new/example` (2), `native_splash_screen/.../example` (1), `third_party/fastforge` examples/fixtures (8).

## Shared Artifact: Import Rewrite Script

Created once in Task 1 at `/tmp/rewrite_material_imports.py`. Every later task reuses it.

```python
#!/usr/bin/env python3
"""Rewrite deprecated Flutter material/cupertino imports.

Usage: python3 /tmp/rewrite_material_imports.py <root-dir> [<root-dir> ...]
"""
import pathlib
import sys

REPLACEMENTS = (
    ("package:flutter/material.dart", "package:material_ui/material_ui.dart"),
    ("package:flutter/cupertino.dart", "package:cupertino_ui/cupertino_ui.dart"),
)

changed = 0
for root in sys.argv[1:]:
    root_path = pathlib.Path(root)
    if not root_path.exists():
        continue
    for path in sorted(root_path.rglob("*.dart")):
        text = path.read_text(encoding="utf-8")
        new = text
        for old, new_uri in REPLACEMENTS:
            new = new.replace(old, new_uri)
        if new != text:
            path.write_text(new, encoding="utf-8")
            changed += 1
print(f"rewrote {changed} files")
```

---

### Task 1: Initialize workspace dependencies and migrate the root app

**Files:**
- Modify: `client/pubspec.yaml`, `client/pubspec.lock`
- Modify: `client/lib/**/*.dart`, `client/test/**/*.dart`
- Create (temp, not committed): `/tmp/rewrite_material_imports.py`

**Interfaces:**
- Consumes: the worktree created by `EnterWorktree`.
- Produces: initialized submodule checkouts; the shared rewrite script; a migrated and committed root package with a green `flutter analyze`.

- [ ] **Step 1: Initialize the submodules the root pubspec depends on**

Run from the worktree root:

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
git submodule update --init --recursive \
  client/packages/shared_ui \
  client/packages/flutter_alacritty \
  client/packages/re-editor \
  client/packages/flutter_pty_new \
  client/packages/native_splash_screen \
  client/packages/acpd \
  client/packages/dartssh2
test -f client/packages/shared_ui/pubspec.yaml && echo SUBMODULES_OK
```

Expected: `SUBMODULES_OK`. (Linked-worktree submodules are cloned into `.git/worktrees/material-ui-migration/modules/`.)

- [ ] **Step 2: Resolve the root package and capture the analysis baseline**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client
flutter pub get
flutter analyze lib > /tmp/root-lib-before.txt 2>&1 || true
flutter analyze test > /tmp/root-test-before.txt 2>&1 || true
```

Expected: `flutter pub get` succeeds; both baseline files contain the current analyzer output. Analyze `lib` and `test` separately so nested packages without a local `.dart_tool` do not pollute the result.

- [ ] **Step 3: Create the rewrite script**

Write `/tmp/rewrite_material_imports.py` with the exact content from the "Shared Artifact" section above.

```bash
chmod +x /tmp/rewrite_material_imports.py
```

- [ ] **Step 4: Rewrite root imports**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client
python3 /tmp/rewrite_material_imports.py lib test
```

Expected: `rewrote 990 files` (584 lib + 406 test; small drift is acceptable if files were added).

- [ ] **Step 5: Prove the old imports are gone**

```bash
grep -rn "package:flutter/material.dart\|package:flutter/cupertino.dart" lib test --include=*.dart | wc -l
grep -rl "package:material_ui/material_ui.dart" lib test --include=*.dart | wc -l
```

Expected: first command prints `0`; second prints the migrated file count (990).

- [ ] **Step 6: Confirm the red state (missing dependency)**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client
flutter analyze lib > /tmp/root-lib-red.txt 2>&1 || true
grep -c "Target of URI doesn't exist: 'package:material_ui/material_ui.dart'" /tmp/root-lib-red.txt
```

Expected: a count greater than `0`.

- [ ] **Step 7: Declare the dependency and resolve**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client
flutter pub add "material_ui:^1.12.0"
grep -n "material_ui" pubspec.yaml
```

Expected: `pubspec.yaml` contains `material_ui: ^1.12.0` under `dependencies:`.

- [ ] **Step 8: Confirm green and compare against baseline**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client
flutter analyze lib > /tmp/root-lib-after.txt 2>&1 || true
flutter analyze test > /tmp/root-test-after.txt 2>&1 || true
diff <(sort /tmp/root-lib-before.txt) <(sort /tmp/root-lib-after.txt)
diff <(sort /tmp/root-test-before.txt) <(sort /tmp/root-test-after.txt)
```

Expected: the diffs contain only removed lines that mention `package:flutter/material.dart` (or are empty), plus only the expected cross-package type-identity errors described in Global Constraints (the root cannot be clean until Tasks 2–7 migrate the producing packages). They must not introduce `uri_does_not_exist`, `undefined_identifier`, or `ambiguous_import` findings. If they do, fix the specific symbol (for example add `import 'package:cupertino_ui/cupertino_ui.dart';` where a Cupertino-only symbol moved) and re-run until clean. Also register the `material_ui` localization delegate: `MaterialLocalizations` is a `material_ui` type, so `client/lib/l10n/l10n_compat.dart` must hide the SDK `GlobalMaterialLocalizations` and import `material_ui`'s copy; tests that import both libraries narrow the `flutter_localizations` import to `show GlobalWidgetsLocalizations, GlobalCupertinoLocalizations`.

- [ ] **Step 9: Commit the root migration**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
git add client/pubspec.yaml client/pubspec.lock client/lib client/test
git commit -m "refactor(ui): migrate app imports to package:material_ui"
git status --short
```

Expected: commit succeeds; only submodule pointers may remain modified later.

---

### Task 2: Migrate `ai_message_ui` and `tp_markdown`

**Files:**
- Modify: `client/packages/ai_message_ui/{pubspec.yaml,pubspec.lock,lib,test}`
- Modify: `client/packages/tp_markdown/{pubspec.yaml,pubspec.lock,lib,test}`

**Interfaces:**
- Consumes: `/tmp/rewrite_material_imports.py` (Task 1).
- Produces: two migrated regular packages committed in the superproject.

- [ ] **Step 1: Baseline `ai_message_ui`**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/ai_message_ui
flutter pub get
flutter analyze lib > /tmp/ai-lib-before.txt 2>&1 || true
flutter analyze test > /tmp/ai-test-before.txt 2>&1 || true
```

- [ ] **Step 2: Rewrite, prove old imports gone, confirm red**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/ai_message_ui
python3 /tmp/rewrite_material_imports.py lib test
grep -rn "package:flutter/material.dart" lib test --include=*.dart | wc -l
flutter analyze lib > /tmp/ai-lib-red.txt 2>&1 || true
grep -c "Target of URI doesn't exist: 'package:material_ui/material_ui.dart'" /tmp/ai-lib-red.txt
```

Expected: `rewrote 82 files`; grep prints `0`; the red grep prints a count above `0`.

- [ ] **Step 3: Add dependency, confirm green, diff**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/ai_message_ui
flutter pub add "material_ui:^1.12.0"
flutter analyze lib > /tmp/ai-lib-after.txt 2>&1 || true
flutter analyze test > /tmp/ai-test-after.txt 2>&1 || true
diff <(sort /tmp/ai-lib-before.txt) <(sort /tmp/ai-lib-after.txt)
diff <(sort /tmp/ai-test-before.txt) <(sort /tmp/ai-test-after.txt)
```

Expected: no new analyzer lines beyond removed deprecated-import reports. Fix any real error before continuing.

- [ ] **Step 4: Repeat for `tp_markdown`**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/tp_markdown
flutter pub get
flutter analyze lib > /tmp/tpmd-lib-before.txt 2>&1 || true
flutter analyze test > /tmp/tpmd-test-before.txt 2>&1 || true
python3 /tmp/rewrite_material_imports.py lib test
grep -rn "package:flutter/material.dart" lib test --include=*.dart | wc -l
flutter pub add "material_ui:^1.12.0"
flutter analyze lib > /tmp/tpmd-lib-after.txt 2>&1 || true
flutter analyze test > /tmp/tpmd-test-after.txt 2>&1 || true
diff <(sort /tmp/tpmd-lib-before.txt) <(sort /tmp/tpmd-lib-after.txt)
diff <(sort /tmp/tpmd-test-before.txt) <(sort /tmp/tpmd-test-after.txt)
```

Expected: `rewrote 26 files`; grep prints `0`; no new analyzer lines.

- [ ] **Step 5: Commit both packages**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
git add client/packages/ai_message_ui client/packages/tp_markdown
git commit -m "refactor(ui): migrate ai_message_ui and tp_markdown to material_ui"
```

---

### Task 3: Migrate `panes` and `window_manager`

**Files:**
- Modify: `client/packages/panes/{pubspec.yaml,lib,test}`
- Modify: `client/packages/window_manager/{pubspec.yaml,lib}`

**Interfaces:**
- Consumes: `/tmp/rewrite_material_imports.py` (Task 1).
- Produces: two migrated regular packages committed in the superproject.

- [ ] **Step 1: Baseline `panes`**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/panes
flutter pub get
flutter analyze lib > /tmp/panes-lib-before.txt 2>&1 || true
flutter analyze test > /tmp/panes-test-before.txt 2>&1 || true
```

- [ ] **Step 2: Rewrite, add dependency, verify**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/panes
python3 /tmp/rewrite_material_imports.py lib test
grep -rn "package:flutter/material.dart" lib test --include=*.dart | wc -l
flutter pub add "material_ui:^1.12.0"
flutter analyze lib > /tmp/panes-lib-after.txt 2>&1 || true
flutter analyze test > /tmp/panes-test-after.txt 2>&1 || true
diff <(sort /tmp/panes-lib-before.txt) <(sort /tmp/panes-lib-after.txt)
diff <(sort /tmp/panes-test-before.txt) <(sort /tmp/panes-test-after.txt)
```

Expected: `rewrote 6 files`; grep prints `0`; no new analyzer lines. Do not add `pubspec.lock` (it is untracked).

- [ ] **Step 3: Baseline, rewrite, and verify `window_manager`**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/window_manager
flutter pub get
flutter analyze lib > /tmp/wm-lib-before.txt 2>&1 || true
python3 /tmp/rewrite_material_imports.py lib
grep -rn "package:flutter/material.dart" lib --include=*.dart | wc -l
flutter pub add "material_ui:^1.12.0"
flutter analyze lib > /tmp/wm-lib-after.txt 2>&1 || true
diff <(sort /tmp/wm-lib-before.txt) <(sort /tmp/wm-lib-after.txt)
```

Expected: `rewrote 7 files`; grep prints `0`; no new analyzer lines. Then remove the generated, untracked lock so the worktree stays clean:

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/window_manager
rm -f pubspec.lock
git status --short
```

Expected: no output.

- [ ] **Step 4: Commit both packages**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
git add client/packages/panes/pubspec.yaml client/packages/panes/lib client/packages/panes/test
git add client/packages/window_manager/pubspec.yaml client/packages/window_manager/lib
git commit -m "refactor(ui): migrate panes and window_manager to material_ui"
```

---

### Task 4: Migrate the seven `teampilot-agent-*` packages

**Files:**
- Modify: `client/packages/teampilot-agents/teampilot-agent-{antigravity,claude,codebuddy,flashskyai,grok,opencode,qoder}/{pubspec.yaml,pubspec.lock,lib,test}`

**Interfaces:**
- Consumes: `/tmp/rewrite_material_imports.py` (Task 1).
- Produces: seven migrated agent packages in one superproject commit.

- [ ] **Step 1: Run baseline, rewrite, dependency add, and verification per package**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/teampilot-agents
for p in antigravity claude codebuddy flashskyai grok opencode qoder; do
  cd "teampilot-agent-$p"
  flutter pub get
  flutter analyze lib > "/tmp/agent-$p-lib-before.txt" 2>&1 || true
  python3 /tmp/rewrite_material_imports.py lib test
  echo "$p old-imports-left: $(grep -rn 'package:flutter/material.dart' lib test --include=*.dart | wc -l)"
  flutter pub add "material_ui:^1.12.0"
  flutter analyze lib > "/tmp/agent-$p-lib-after.txt" 2>&1 || true
  diff <(sort "/tmp/agent-$p-lib-before.txt") <(sort "/tmp/agent-$p-lib-after.txt")
  cd ..
done
```

Expected total: `12` files rewritten across the seven packages; each `old-imports-left` is `0`; each diff shows no new analyzer lines. Fix any real error inline before continuing.

- [ ] **Step 2: Commit the agent packages**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
git add \
  client/packages/teampilot-agents/teampilot-agent-antigravity \
  client/packages/teampilot-agents/teampilot-agent-claude \
  client/packages/teampilot-agents/teampilot-agent-codebuddy \
  client/packages/teampilot-agents/teampilot-agent-flashskyai \
  client/packages/teampilot-agents/teampilot-agent-grok \
  client/packages/teampilot-agents/teampilot-agent-opencode \
  client/packages/teampilot-agents/teampilot-agent-qoder
git commit -m "refactor(ui): migrate teampilot agent packages to material_ui"
```

---

### Task 5: Migrate the `shared_ui` submodule

**Files:**
- In `client/packages/shared_ui`: modify `pubspec.yaml`, `pubspec.lock`, `lib/**/*.dart`, `test/**/*.dart`
- Branch: `material-ui-migration`

**Interfaces:**
- Consumes: `/tmp/rewrite_material_imports.py` (Task 1); initialized submodule (Task 1).
- Produces: a committed `material-ui-migration` branch inside the worktree's `shared_ui` clone (203 files).

- [ ] **Step 1: Create the branch and baseline**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/shared_ui
git switch -c material-ui-migration
flutter pub get
flutter analyze lib > /tmp/shared-lib-before.txt 2>&1 || true
flutter analyze test > /tmp/shared-test-before.txt 2>&1 || true
```

- [ ] **Step 2: Rewrite, prove old imports gone, confirm red**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/shared_ui
python3 /tmp/rewrite_material_imports.py lib test
grep -rn "package:flutter/material.dart" lib test --include=*.dart | wc -l
flutter analyze lib > /tmp/shared-lib-red.txt 2>&1 || true
grep -c "Target of URI doesn't exist: 'package:material_ui/material_ui.dart'" /tmp/shared-lib-red.txt
```

Expected: `rewrote 203 files`; grep prints `0`; red grep count above `0`.

- [ ] **Step 3: Add dependency, confirm green, diff**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/shared_ui
flutter pub add "material_ui:^1.12.0"
flutter analyze lib > /tmp/shared-lib-after.txt 2>&1 || true
flutter analyze test > /tmp/shared-test-after.txt 2>&1 || true
diff <(sort /tmp/shared-lib-before.txt) <(sort /tmp/shared-lib-after.txt)
diff <(sort /tmp/shared-test-before.txt) <(sort /tmp/shared-test-after.txt)
```

Expected: no new analyzer lines beyond removed deprecated-import reports.

- [ ] **Step 4: Commit inside the submodule**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/shared_ui
git add pubspec.yaml pubspec.lock lib test
git commit -m "refactor: migrate material imports to package:material_ui"
git status --short
git rev-parse HEAD
```

Expected: clean status; note the printed commit SHA for Task 7.

---

### Task 6: Migrate the `flutter_alacritty` and `re-editor` submodules

**Files:**
- In `client/packages/flutter_alacritty`: modify `pubspec.yaml`, `pubspec.lock`, `lib`, `test` (34 files)
- In `client/packages/re-editor`: modify `pubspec.yaml`, `lib`, `test` (6 material + 1 cupertino; `pubspec.lock` is untracked)

**Interfaces:**
- Consumes: `/tmp/rewrite_material_imports.py` (Task 1); initialized submodules (Task 1).
- Produces: committed `material-ui-migration` branches in both submodule clones.

- [ ] **Step 1: `flutter_alacritty` — branch, baseline, rewrite, verify**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/flutter_alacritty
git switch -c material-ui-migration
flutter pub get
flutter analyze lib > /tmp/alacritty-lib-before.txt 2>&1 || true
flutter analyze test > /tmp/alacritty-test-before.txt 2>&1 || true
python3 /tmp/rewrite_material_imports.py lib test
grep -rn "package:flutter/material.dart" lib test --include=*.dart | wc -l
flutter pub add "material_ui:^1.12.0"
flutter analyze lib > /tmp/alacritty-lib-after.txt 2>&1 || true
flutter analyze test > /tmp/alacritty-test-after.txt 2>&1 || true
diff <(sort /tmp/alacritty-lib-before.txt) <(sort /tmp/alacritty-lib-after.txt)
diff <(sort /tmp/alacritty-test-before.txt) <(sort /tmp/alacritty-test-after.txt)
```

Expected: `rewrote 34 files`; grep prints `0`; no new analyzer lines.

- [ ] **Step 2: Commit `flutter_alacritty`**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/flutter_alacritty
git add pubspec.yaml pubspec.lock lib test
git commit -m "refactor: migrate material imports to package:material_ui"
git rev-parse HEAD
```

- [ ] **Step 3: `re-editor` — branch, baseline, rewrite, verify**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/re-editor
git switch -c material-ui-migration
flutter pub get
flutter analyze lib > /tmp/reeditor-lib-before.txt 2>&1 || true
flutter analyze test > /tmp/reeditor-test-before.txt 2>&1 || true
python3 /tmp/rewrite_material_imports.py lib test
grep -rn "package:flutter/material.dart\|package:flutter/cupertino.dart" lib test --include=*.dart | wc -l
flutter pub add "material_ui:^1.12.0" "cupertino_ui:^1.1.7"
flutter analyze lib > /tmp/reeditor-lib-after.txt 2>&1 || true
flutter analyze test > /tmp/reeditor-test-after.txt 2>&1 || true
diff <(sort /tmp/reeditor-lib-before.txt) <(sort /tmp/reeditor-lib-after.txt)
diff <(sort /tmp/reeditor-test-before.txt) <(sort /tmp/reeditor-test-after.txt)
```

Expected: `rewrote 7 files` (6 material + 1 cupertino); grep prints `0`; no new analyzer lines. If a symbol is missing after the split, add the matching import (`material_ui` or `cupertino_ui`) and re-run.

- [ ] **Step 4: Commit `re-editor`**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client/packages/re-editor
git add pubspec.yaml lib test
git commit -m "refactor: migrate material imports to package:material_ui"
rm -f pubspec.lock
git status --short
git rev-parse HEAD
```

Expected: clean status after removing the generated, untracked lock; note the printed commit SHA for Task 7.

---

### Task 7: Transfer submodule commits and record the gitlinks

**Files:**
- Modify: superproject gitlink entries for `client/packages/shared_ui`, `client/packages/flutter_alacritty`, `client/packages/re-editor`

**Interfaces:**
- Consumes: committed submodule branches from Tasks 5 and 6.
- Produces: submodule branches present in the main checkout's `.git/modules/...`; one superproject commit updating the three gitlinks.

- [ ] **Step 1: Verify the submodule commits exist**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
git -C client/packages/shared_ui log -1 --oneline
git -C client/packages/flutter_alacritty log -1 --oneline
git -C client/packages/re-editor log -1 --oneline
```

Expected: each prints the `refactor: migrate material imports...` commit.

- [ ] **Step 2: Copy the branches into the main checkout's module repos (local push, no network)**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
for name in shared_ui flutter_alacritty re-editor; do
  git -C "client/packages/$name" push \
    "/home/hhoa/git/hhoa/teampilot/.git/modules/client/packages/$name" \
    "HEAD:refs/heads/material-ui-migration"
done
```

Expected: three `* [new branch] HEAD -> material-ui-migration` lines. If a branch already exists from a rerun, use `+HEAD:refs/heads/material-ui-migration` for that submodule only.

- [ ] **Step 3: Verify the branches are visible in the main checkout**

```bash
for name in shared_ui flutter_alacritty re-editor; do
  echo -n "$name main-checkout: "
  git -C "/home/hhoa/git/hhoa/teampilot/client/packages/$name" rev-parse --verify material-ui-migration
done
```

Expected: each prints a commit SHA.

- [ ] **Step 4: Stage the gitlinks and confirm the exact changes**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
git add client/packages/shared_ui client/packages/flutter_alacritty client/packages/re-editor
git status --short
git diff --cached --submodule
```

Expected: exactly three modified submodule entries; each `Subproject commit` changes from the old to the new SHA. No other files staged.

- [ ] **Step 5: Commit the superproject gitlink update**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
git commit -m "chore(submodules): record material_ui migration commits"
```

---

### Task 8: Final verification

**Files:**
- No source changes expected. Commit only if verification reveals a real regression.

**Interfaces:**
- Consumes: all prior tasks.
- Produces: evidence that the migration is complete and green.

- [ ] **Step 1: Prove zero old imports in scope**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client
grep -rn "package:flutter/material.dart\|package:flutter/cupertino.dart" \
  lib test \
  packages/shared_ui/lib packages/shared_ui/test \
  packages/flutter_alacritty/lib packages/flutter_alacritty/test \
  packages/re-editor/lib packages/re-editor/test \
  packages/ai_message_ui/lib packages/ai_message_ui/test \
  packages/tp_markdown/lib packages/tp_markdown/test \
  packages/panes/lib packages/panes/test \
  packages/window_manager/lib \
  packages/teampilot-agents/*/lib packages/teampilot-agents/*/test \
  --include=*.dart
```

Expected: no output, except the single documented interop boundary in
`client/lib/widgets/compose/compose_trigger_field.dart` (prefixed legacy import,
suppressed with `// ignore: deprecated_member_use`) that `extended_text_field`
17.x requires.

- [ ] **Step 2: Root analyzer unchanged relative to the migrated baseline**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client
flutter analyze lib > /tmp/root-lib-final.txt 2>&1 || true
flutter analyze test > /tmp/root-test-final.txt 2>&1 || true
diff <(sort /tmp/root-lib-after.txt) <(sort /tmp/root-lib-final.txt)
diff <(sort /tmp/root-test-after.txt) <(sort /tmp/root-test-final.txt)
```

Expected: empty diffs (or only unrelated pre-existing changes). No material/cupertino deprecation lines. With every producing package migrated, the total issue count for `lib` and `test` must be at or below the Task 1 baseline (658 lib / 479 test). If the residual cross-package type-identity errors remain, identify the unmigrated producer and fix it under this task before finishing. Also confirm `client/lib/l10n/l10n_compat.dart` uses `material_ui`'s `GlobalMaterialLocalizations` and check whether `GlobalCupertinoLocalizations` should come from `cupertino_ui`; record the decision in the commit message or, if changed, commit it with the localization fix.

Decision record (resolved in Task 8): `l10n_compat.dart` uses `GlobalMaterialLocalizations.delegates` from `material_ui`, which bundles the `material_ui`, `cupertino_ui`, and widgets delegates — so the deprecated `flutter_localizations` cupertino delegate is no longer registered and the five affected widget tests use `cupertino_ui`'s `GlobalCupertinoLocalizations`. The residual producers were third-party, not in-repo: `google_fonts` and `flex_color_scheme` are upgraded to `^9.0.0` (both 9.x depend on `material_ui`; flex 9.0's removed APIs are unused), and `extended_text_field` 17.x is bridged at its single call site because no migrated release exists. flex_color_scheme 9 also changes the seeded light-theme on-container tone default to match Flutter 3.47 `ColorScheme.fromSeed`; the app accepts the new default.

- [ ] **Step 3: Run the full test suite once**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client
dart run tool/run_tests.dart
```

Run it in the background if the harness supports it (it can take a long time and holds the suite lock). Monitor with:

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration/client
dart run tool/test_status.dart
```

Expected: all tests pass. If a failure is caused by the import split, fix it, re-run the affected test file, then commit with:

```bash
git add <fixed files>
git commit -m "fix(ui): resolve material_ui migration regressions"
```

- [ ] **Step 4: Confirm a clean worktree**

```bash
cd /home/hhoa/git/hhoa/teampilot/.qoder/worktrees/material-ui-migration
git status --short
for name in shared_ui flutter_alacritty re-editor; do
  echo -n "$name: "
  git -C "client/packages/$name" status --short
  echo
done
```

Expected: no output from any command.
