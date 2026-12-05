# AGENTS.md

Guidance for Claude Code and other AI assistants working in this repository.
Read the docs below as needed instead of keeping them in context.

**TeamPilot** is a Flutter client (`client/`, package `teampilot`, data ID `com.hhoa.teampilot`) that manages **workspaces**, **team launch identities**, sessions, skills, plugins, and extensions, and embeds terminals running AI agent CLIs (local PTY on desktop, or SSH — always on Android, optional on desktop). The home UI is an Apifox-style workspace shell with a built-in IDE (file tree, editor, Git, worktrees).

All app code lives under `client/lib/` (cubits, pages, repositories, services, models). Vendored deps: `client/packages/` (git submodules: xterm, flutter_pty_new, dartssh2, re-editor, flutter_alacritty, **shared_ui**).

| Doc | Read when |
|-----|-----------|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Core concepts, `services/chat/` directory rules (stages vs features), ports, member placement, "where to change code", routes |
| [docs/cli-architecture.md](docs/cli-architecture.md) | Adding or changing a CLI: tool definitions + capability pattern, anti-patterns |
| [docs/pty-fullscreen-delivery.md](docs/pty-fullscreen-delivery.md) | Full-screen TUI prompt delivery: state machine (staging/pasted/awaitingAck), paste-ack vs submit-ack, time budgets |
| [docs/workspace-storage-layout.md](docs/workspace-storage-layout.md) | On-disk layout under `<teampilotRoot>` |
| [docs/CODE_QUALITY.md](docs/CODE_QUALITY.md) | Layering, file size limits, UI/state conventions, testing conventions |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Clone, commands, tests (incl. test-loop rules), packaging, CI |
| [docs/DEBUGGING.md](docs/DEBUGGING.md) | Systematic debugging process |
| [docs/flutter-patches.md](docs/flutter-patches.md) | Mandatory Flutter SDK patches (apply / add / CI) |
| [docs/PERFORMANCE_ANALYSIS.md](docs/PERFORMANCE_ANALYSIS.md) | DevTools performance JSON offline analysis (`tool/analyze_performance_json.dart`) |
| [README.md](README.md) / [README.zh.md](README.zh.md) | User-facing |

## Hard rules

- **Never invoke `flutter test` directly** — always `cd client && dart run tool/run_tests.dart <paths/options>`; concurrent direct runs corrupt the shared build cache (details: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#tests)).
- **Test loop: fast inner, slow outer.** Inner loop is `flutter analyze`; verify with the test file(s) covering your change (see the change→verification table in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#which-changes-need-the-full-suite)). Do **not** run the full suite for a local change.
- **Full suite is the exception.** Run `cd client && dart run tool/run_tests.dart` (full, background) only for the cross-cutting changes in that table and once before delivery; CI runs it on every `client/**` push/PR. `dart run tool/test_status.dart` lists in-progress/completed runs and `--tail` follows a log without taking the suite lock; `--reuse` skips a full run already green for the current clean HEAD.
- **Member placement:** always `sessionRosterMembers(session, team)` (native writers: `cliTeamRosterMembers` / `runtimeRosterMembers`) — never raw `team.members` or stale `replicas` (details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#member-placement-machines)).
- **`services/chat/` directories:** only lifecycle **stages** or named **features**; keep `team_bus` / `team_generation` names; ports live in the owning feature (details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#serviceschat--team-session-product-line)).
- **Paths:** injected `HomeStorage` / `RuntimeContextRegistry` — never `Directory.current` for workspace or app data roots.
- **CLIs:** add/extend a `CliToolDefinition` + capabilities under `services/cli/registry/`; never scatter `if (cli == …)` checks across features.
- **Isolate workers:** long-lived workers go through `client/packages/teampilot_isolate/` (`WorkerLauncher` + `WorkerRpcClient`/`WorkerRpcHost`); don't hand-write `Isolate.spawn`, ready handshakes, request-id maps, or kill/detach logic. One-shot CPU work uses `runCompute`.
- **Logging:** user errors → l10n; diagnostics → `AppLogger`; no `print`.
- **l10n:** slang-based; generic feature strings live in `client/lib/i18n/<feature>_en.i18n.json` / `_zh.i18n.json`, and agent-owned strings live in `client/packages/teampilot-agents/<agent>/assets/i18n/<engine>_<locale>.i18n.json`. Do not add `templates.json` or shared agent translation templates. Regenerate with `cd client && dart run tool/generate_l10n.dart` (never via build_runner); the script collects sources and validates en/zh key/placeholder parity before invoking Slang. Access via `context.l10n.<ns>.<key>`; see `client/slang.yaml`. Generic feature copy must stay agent-neutral; agent names, paths, commands, and behavior notes belong to the agent package or capability parameters.
- Do not commit `client/google_fonts/` (gitignored); run `dart run tool/sync_bundled_google_fonts.dart` when touching zh UI fonts.
- Terminal input hooks: filter ANSI CSI sequences (`FirstUserLineCapture`, `BusUserLineCapture`).
- **Tests:** mock subprocess/filesystem via constructor injection; cubit tests that need a home plane use `setUpTestAppStorage()` / `tearDownTestAppStorage()` (shared `testHomeStorage`) in `client/test/support/post_frame_test_harness.dart` + `test_runtime_context.dart`.
- New integration tests: `@Tags(['integration'])` from `package:test`.
- **Extension:** install/uninstall is desktop-local until the design spec remote path is done; keep `ExtensionAcquisitionEngine` URL checks for `script` acquire kind.

Layering, file-size limits, `pages/` vs `widgets/` vs `shared_ui`, test fakes, and other conventions: **[docs/CODE_QUALITY.md](docs/CODE_QUALITY.md)**.
