import 'dart:io';

import 'package:mock_model_gateway/scenarios/mixed_collab_3plus.dart';
import 'package:mock_model_gateway/scenarios/simple_3turn.dart';
import 'package:teampilot/services/catalog/catalog_mcp_constants.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot_common/agent_id.dart';

import 'cli_test_profile_claude_boot.dart';
import 'cli_test_profile_codex_boot.dart';
import 'cli_test_profile_flashskyai_boot.dart';
import 'cli_test_profile_opencode_boot.dart';

/// Wire protocol the mock gateway should speak for a CLI matrix cell.
enum CliTestWire {
  anthropic,
  openaiChat,
  openaiResponses,

  /// Cursor cloud ConnectRPC (`aiserver.v1`) — not OpenAI/Anthropic.
  ///
  /// Task 15 spike (2026-07-22, cursor-agent 2026.07.17-3e2a980): public
  /// binary cannot route model traffic to loopback without Cursor cloud.
  /// See [_cursor] `gatewayRedirectNotes`. L2 cells **BLOCKED**.
  cursor,
}

/// How the CLI consumes TeamBus (mirrors [TeamBehaviorCapability]).
enum CliTestBusStyle {
  /// Parks in long-blocking `wait_for_message` (claude/codex/opencode/…).
  longWait,

  /// Idle-at-prompt + stdin doorbell + short MCP (`read_messages`).
  doorbell,
}

/// Opaque PTY/session handle for boot hooks until the L2 harness lands.
typedef CliTestSessionHandle = Object;

/// Maps logical recipe `toolRef` → on-wire tool name for one CLI.
typedef CliTestToolNameMapper = String Function(String toolRef);

/// Per-CLI knobs for mock-gateway matrix L2 cells (Task 7).
///
/// Does **not** own the harness (Task 8). Boot / fullscreen hooks are stubs
/// until L2 cells wire real PTY automation.
final class CliTestProfile {
  CliTestProfile({
    required this.tool,
    required this.wire,
    required this.toolName,
    required this.assistantVisibleMarkers,
    required this.binaryName,
    required this.resolveBinary,
    required this.bootToPrompt,
    required this.dismissBootGates,
    this.providerType,
    this.fullscreenDeliverNotes = '',
    this.gatewayRedirectNotes = '',
    this.collabLeadMarkers = const [markLead1, markLead2, markLeadDone],
    this.collabWorkerMarkers = const [markWorker1],
  });

  final AgentId tool;
  final CliTestWire wire;

  /// Optional provider catalog `provider_type` pin (flashskyai → `openai`).
  final String? providerType;

  /// PATH / prefs executable basename (e.g. `claude`, `cursor-agent`).
  final String binaryName;

  /// Resolves [binaryName] on PATH; `null` when missing (L2 skip reason).
  final String? Function() resolveBinary;

  /// Logical `teambus.*` / `catalog.*` / `native.*` → CLI on-wire tool name.
  final CliTestToolNameMapper toolName;

  /// Simple-recipe PTY / bubble markers ([markA1]/[markA2]/[markA3]).
  final List<String> assistantVisibleMarkers;

  /// Lead-seat markers for mixed/native collab recipes.
  final List<String> collabLeadMarkers;

  /// Worker-seat markers for mixed/native collab recipes.
  final List<String> collabWorkerMarkers;

  /// Wait until the CLI composer/prompt is ready (stub until L2).
  final Future<bool> Function(CliTestSessionHandle session) bootToPrompt;

  /// Dismiss trust / API-key / update modals (stub until L2).
  final Future<void> Function(CliTestSessionHandle session) dismissBootGates;

  /// Notes for fullscreen paste / CR ACK (harness may specialize later).
  final String fullscreenDeliverNotes;

  /// How to point the CLI at the loopback gateway (baseUrl / fake creds).
  final String gatewayRedirectNotes;

  /// Derived from production [AgentCapabilityCatalog.supportsNativeTeam] — not a
  /// hand-maintained duplicate.
  bool get supportsNativeTeam => AgentCatalog.instance.supportsNativeTeam(tool);

  /// Derived from [TeamBehaviorCapability.longBlockingWaitForMessage].
  CliTestBusStyle get busStyle {
    final bus = AgentCatalog.instance.capability<TeamBehaviorCapability>(tool);
    if (bus != null && !bus.longBlockingWaitForMessage) {
      return CliTestBusStyle.doorbell;
    }
    return CliTestBusStyle.longWait;
  }

  /// Cheap gateway wiring hints for provider config / env injection.
  Map<String, String> gatewayCredentialHints(String gatewayBaseUrl) {
    final base = gatewayBaseUrl.replaceAll(RegExp(r'/+$'), '');
    // OpenAI-compatible CLIs (flashskyai/opencode) treat base_url as the
    // `/v1` root and append `/chat/completions`. Anthropic uses the host root
    // and appends `/v1/messages` itself.
    final effectiveBase = switch (wire) {
      CliTestWire.openaiChat ||
      CliTestWire.openaiResponses => base.endsWith('/v1') ? base : '$base/v1',
      CliTestWire.anthropic || CliTestWire.cursor => base,
    };
    final hints = <String, String>{
      'baseUrl': effectiveBase,
      'apiKey': 'test-key',
    };
    if (providerType != null) {
      hints['provider_type'] = providerType!;
    }
    return hints;
  }

  /// Default thread matchers: substring containment (harness may override).
  bool matchesUserBubble(String haystack, String expectedUserText) =>
      haystack.contains(expectedUserText);

  bool matchesAssistantMarker(String haystack, String marker) =>
      haystack.contains(marker);
}

/// Factory for the launch-supported CLIs.
abstract final class CliTestProfiles {
  CliTestProfiles._();

  static CliTestProfile forTool(AgentId tool) {
    return switch (tool.value) {
      'claude' => _claude,
      'flashskyai' => _flashskyai,
      'codex' => _codex,
      'opencode' => _opencode,
      'cursor' => _cursor,
      'gemini' => _gemini,
      'codebuddy' => _codebuddy,
      'copilot' => _copilot,
      'antigravity' => _antigravity,
      'qoder' => _qoder,
      'qoder-cn' => _qoderCn,
      'grok' => _grok,
      'doubao' => _doubao,
      _ => throw ArgumentError.value(
        tool.value,
        'tool',
        'no CliTestProfile for agent identity',
      ),
    };
  }

  static final CliTestProfile _claude = CliTestProfile(
    tool: const AgentId('claude'),
    wire: CliTestWire.anthropic,
    binaryName: 'claude',
    resolveBinary: () => whichOnPath('claude'),
    toolName: mapMcpPrefixedToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: (session) async {
      if (session is! TerminalSession) return false;
      return bootClaudeToPrompt(session);
    },
    dismissBootGates: (session) async {
      if (session is! TerminalSession) return;
      await dismissClaudeBootGates(session);
    },
    fullscreenDeliverNotes:
        'Fullscreen paste + grid ACK (ClaudeTerminalBehavior).',
    gatewayRedirectNotes:
        'Point Anthropic-compatible base URL at gateway /v1/messages; '
        'inject fake API key via provider credentials.',
  );

  static final CliTestProfile _flashskyai = CliTestProfile(
    tool: const AgentId('flashskyai'),
    wire: CliTestWire.openaiChat,
    providerType: 'openai',
    binaryName: 'flashskyai',
    resolveBinary: () => whichOnPath('flashskyai'),
    // Claude-shaped mcpServers → same mcp__teammate-bus__* wire names until
    // an L2 probe proves otherwise.
    toolName: mapMcpPrefixedToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: (session) async {
      if (session is! TerminalSession) return false;
      return bootFlashskyaiToPrompt(session);
    },
    dismissBootGates: (session) async {
      if (session is! TerminalSession) return;
      await dismissFlashskyaiBootGates(session);
    },
    fullscreenDeliverNotes:
        'Fullscreen paste + grid ACK (FlashskyaiTerminalBehavior; Ink ❯).',
    gatewayRedirectNotes:
        'Pin provider_type=openai; OpenAI Chat Completions at gateway '
        '/v1/chat/completions.',
  );

  static final CliTestProfile _codex = CliTestProfile(
    tool: const AgentId('codex'),
    wire: CliTestWire.openaiResponses,
    binaryName: 'codex',
    resolveBinary: () => whichOnPath('codex'),
    // Codex Responses exposes MCP as namespace tools; wire names use
    // `mcp__<server>::<tool>` so the Responses SSE encoder can emit
    // `namespace` + short `name` (hyphens in server ids → underscores).
    toolName: mapCodexNamespacedMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: (session) async {
      if (session is! TerminalSession) return false;
      return bootCodexToPrompt(session);
    },
    dismissBootGates: (session) async {
      if (session is! TerminalSession) return;
      await dismissCodexBootGates(session);
    },
    fullscreenDeliverNotes:
        'Fullscreen paste; composerMovesDown CR ACK (CodexTerminalBehavior).',
    gatewayRedirectNotes:
        'Codex wire_api=responses → gateway /v1/responses; fake OpenAI creds.',
  );

  static final CliTestProfile _opencode = CliTestProfile(
    tool: const AgentId('opencode'),
    wire: CliTestWire.openaiChat,
    binaryName: 'opencode',
    resolveBinary: () => whichOnPath('opencode'),
    // OpenCode registers MCP as `<server>_<tool>` (hyphens kept; see
    // anomalyco/opencode mcp/index.ts convertMcpTool keying).
    toolName: mapOpencodeMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: (session) async {
      if (session is! TerminalSession) return false;
      return bootOpencodeToPrompt(session);
    },
    dismissBootGates: (session) async {
      if (session is! TerminalSession) return;
      await dismissOpencodeBootGates(session);
    },
    fullscreenDeliverNotes:
        'Fullscreen paste; anchorCellClears CR ACK (OpencodeTerminalBehavior).',
    gatewayRedirectNotes:
        'Custom provider npm=@ai-sdk/openai-compatible; OpenAI Chat '
        'Completions at gateway /v1/chat/completions (stream: true SSE).',
  );

  static final CliTestProfile _cursor = CliTestProfile(
    tool: const AgentId('cursor'),
    wire: CliTestWire.cursor,
    binaryName: 'cursor-agent',
    resolveBinary: () => whichOnPath('cursor-agent'),
    // Doorbell / short MCP: bare tool ids (no mcp__ prefix). On-wire MCP
    // names remain unverified because L2 never reached a gateway turn.
    toolName: mapShortMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: bootToPromptStub,
    dismissBootGates: dismissBootGatesStub,
    fullscreenDeliverNotes:
        'Fullscreen paste + grid ACK; doorbell via stdin inject + read_messages.',
    gatewayRedirectNotes: _cursorGatewayRedirectSpikeNotes,
  );

  /// Gemini runs through ACP (not a mock-gateway wire), so no L2 matrix cell
  /// exists yet; profile keeps the CLI exhaustive and the L2 skip explicit.
  static final CliTestProfile _gemini = CliTestProfile(
    tool: const AgentId('gemini'),
    wire: CliTestWire.openaiChat,
    binaryName: 'gemini',
    resolveBinary: () => whichOnPath('gemini'),
    toolName: mapShortMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: bootToPromptStub,
    dismissBootGates: dismissBootGatesStub,
    gatewayRedirectNotes:
        'N/A: gemini targets ACP (tasks 4-9), not the mock-gateway matrix. '
        'L2 cells skip until an ACP harness lands.',
  );

  /// CodeBuddy is ACP-only (no PTY), so like Gemini it is outside
  /// the mock-gateway matrix until an ACP harness lands.
  static final CliTestProfile _codebuddy = CliTestProfile(
    tool: const AgentId('codebuddy'),
    wire: CliTestWire.openaiChat,
    binaryName: 'codebuddy',
    resolveBinary: () => whichOnPath('codebuddy'),
    toolName: mapShortMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: bootToPromptStub,
    dismissBootGates: dismissBootGatesStub,
    gatewayRedirectNotes:
        'N/A: codebuddy targets ACP (`codebuddy --acp`), not the '
        'mock-gateway matrix.',
  );

  /// Copilot is ACP-only (`copilot --acp --stdio`), so it stays outside the
  /// mock-gateway matrix until an ACP harness lands.
  static final CliTestProfile _copilot = CliTestProfile(
    tool: const AgentId('copilot'),
    wire: CliTestWire.openaiChat,
    binaryName: 'copilot',
    resolveBinary: () => whichOnPath('copilot'),
    toolName: mapShortMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: bootToPromptStub,
    dismissBootGates: dismissBootGatesStub,
    gatewayRedirectNotes:
        'N/A: copilot targets ACP (`copilot --acp --stdio`), not the '
        'mock-gateway matrix.',
  );

  /// Antigravity is ACP-only (`agy_acp_server`), so like CodeBuddy it is
  /// outside the mock-gateway matrix until an ACP harness lands.
  static final CliTestProfile _antigravity = CliTestProfile(
    tool: const AgentId('antigravity'),
    wire: CliTestWire.openaiChat,
    binaryName: 'agy',
    resolveBinary: () => whichOnPath('agy'),
    toolName: mapShortMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: bootToPromptStub,
    dismissBootGates: dismissBootGatesStub,
    gatewayRedirectNotes:
        'N/A: antigravity targets ACP (`agy_acp_server`), not the '
        'mock-gateway matrix.',
  );

  /// Qoder is ACP-only (`qodercli --acp`), so like CodeBuddy it stays outside
  /// the mock-gateway matrix until an ACP harness lands.
  static final CliTestProfile _qoder = CliTestProfile(
    tool: const AgentId('qoder'),
    wire: CliTestWire.openaiChat,
    binaryName: 'qodercli',
    resolveBinary: () => whichOnPath('qodercli'),
    toolName: mapShortMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: bootToPromptStub,
    dismissBootGates: dismissBootGatesStub,
    gatewayRedirectNotes:
        'N/A: qoder targets ACP (`qodercli --acp`), not the '
        'mock-gateway matrix.',
  );

  /// Grok is ACP-only (`grok agent stdio`), so it stays outside the
  /// mock-gateway matrix until an ACP harness lands.
  static final CliTestProfile _grok = CliTestProfile(
    tool: const AgentId('grok'),
    wire: CliTestWire.openaiChat,
    binaryName: 'grok',
    resolveBinary: () => whichOnPath('grok'),
    toolName: mapShortMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: bootToPromptStub,
    dismissBootGates: dismissBootGatesStub,
    gatewayRedirectNotes:
        'N/A: grok targets ACP (`grok agent stdio`), not the '
        'mock-gateway matrix.',
  );

  /// Doubao speaks ACP through `doubao-acp`, which wraps headless
  /// `doubao -p`. It stays outside the mock-gateway matrix.
  static final CliTestProfile _doubao = CliTestProfile(
    tool: const AgentId('doubao'),
    wire: CliTestWire.openaiChat,
    binaryName: 'doubao',
    resolveBinary: () => whichOnPath('doubao'),
    toolName: mapShortMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: bootToPromptStub,
    dismissBootGates: dismissBootGatesStub,
    gatewayRedirectNotes:
        'N/A: doubao targets ACP (`doubao-acp`), not the '
        'mock-gateway matrix.',
  );

  static final CliTestProfile _qoderCn = CliTestProfile(
    tool: const AgentId('qoder-cn'),
    wire: CliTestWire.openaiChat,
    binaryName: 'qoderclicn',
    resolveBinary: () => whichOnPath('qoderclicn'),
    toolName: mapShortMcpToolRef,
    assistantVisibleMarkers: const [markA1, markA2, markA3],
    bootToPrompt: bootToPromptStub,
    dismissBootGates: dismissBootGatesStub,
    gatewayRedirectNotes:
        'N/A: qoder-cn targets ACP (`qoderclicn --acp`), not the '
        'mock-gateway matrix.',
  );
}

/// Task 15 spike findings (cursor-agent 2026.07.17-3e2a980 on PATH).
///
/// **Verdict: BLOCKED** — cannot hit loopback mock gateway without Cursor
/// cloud. Do not ship fake-green L2 cells or a pretend `cursor_adapter`.
///
/// Tried / observed:
/// 1. Public CLI flags: only `--api-key` / `CURSOR_API_KEY` for Cursor cloud
///    auth. No public `--base-url` / OpenAI-compatible provider pin.
/// 2. Hidden `agent-cli-local` surface exists in the JS bundle
///    (`--base-url`, `--authless`, `--local-agent-api-key`,
///    `CURSOR_LOCAL_AGENT_BASE_URL` / `CURSOR_LOCAL_AGENT_API_KEY`,
///    `ANTHROPIC_BASE_URL` / `ANTHROPIC_AUTH_TOKEN`) and would speak
///    OpenAI Chat or Anthropic Messages to e.g. `http://127.0.0.1:11434/v1`,
///    but is gated on an injected `localAgentRuntime`. Public entry calls
///    `P({})` so runtime is always undefined →
///    `Error: --base-url can only be used with agent-cli-local` (same for
///    `--authless`). `CURSOR_AGENT_CLI_LOCAL_MODE=true` only renames help to
///    `agent-local`; it does **not** unlock local provider routing.
/// 3. `CURSOR_API_ENDPOINT` / `CURSOR_API_BASE_URL` retarget the Cursor
///    backend host (defaults `https://api2.cursor.sh`), but the wire is
///    proprietary ConnectRPC `aiserver.v1` (BidiAppend / RunSSE) — zero
///    `chat/completions` strings in the public bundle. Mocking that is a
///    Cursor backend reimplementation, not our OpenAI/Anthropic adapters,
///    and still is not "loopback-only without cloud protocol".
/// 4. Product catalog is account-only (`CursorProviderPresets.account` with
///    empty `baseUrl`); TeamPilot does not provision a custom Cursor model
///    endpoint for session launch.
/// 5. IDE "Override OpenAI Base URL" is cloud-mediated (Cursor servers call
///    the override; localhost unreachable without a public tunnel) and is
///    not the CLI path the matrix harness launches.
///
/// Unblock options for a human / follow-up:
/// - Ship or obtain a real `agent-cli-local` build that injects
///   `localAgentRuntime`, then reuse OpenAI Chat (or Anthropic) adapters via
///   `CURSOR_LOCAL_AGENT_BASE_URL` + `--authless`.
/// - Or accept Cursor L2 as N/A until Cursor exposes a supported local
///   provider redirect on the public `cursor-agent` binary.
const String _cursorGatewayRedirectSpikeNotes =
    'BLOCKED (Task 15 spike): public cursor-agent has no loopback model '
    'redirect. Hidden agent-cli-local --base-url / CURSOR_LOCAL_AGENT_BASE_URL '
    'exist in-bundle but require localAgentRuntime (not injected in public '
    'P({}) entry). CURSOR_API_ENDPOINT only retargets ConnectRPC aiserver.v1 '
    'cloud protocol — not OpenAI/Anthropic. Do not fake L2 green.';

/// Claude / flashskyai (and best-effort peers): `teambus.X` →
/// `mcp__teammate-bus__X`; `catalog.X` → `mcp__teampilot__X`;
/// `native.TeamCreate` → `TeamCreate`.
String mapMcpPrefixedToolRef(String toolRef) {
  const teambus = 'teambus.';
  if (toolRef.startsWith(teambus)) {
    return 'mcp__${teammateBusMcpServerName}__'
        '${toolRef.substring(teambus.length)}';
  }
  const catalog = 'catalog.';
  if (toolRef.startsWith(catalog)) {
    return 'mcp__${catalogMcpServerName}__'
        '${toolRef.substring(catalog.length)}';
  }
  const native = 'native.';
  if (toolRef.startsWith(native)) {
    return toolRef.substring(native.length);
  }
  return toolRef;
}

/// Codex Responses namespace tools: `teambus.X` → `mcp__teammate_bus::X`;
/// `catalog.X` → `mcp__teampilot::X`.
///
/// Codex sanitizes MCP server ids (`teammate-bus` → `teammate_bus`) and exposes
/// tools under `type: "namespace"`. The Responses encoder splits on `::` into
/// `namespace` + short `name` so Codex can dispatch `tools/call`.
String mapCodexNamespacedMcpToolRef(String toolRef) {
  const teambus = 'teambus.';
  if (toolRef.startsWith(teambus)) {
    final server = teammateBusMcpServerName.replaceAll('-', '_');
    return 'mcp__$server::${toolRef.substring(teambus.length)}';
  }
  const catalog = 'catalog.';
  if (toolRef.startsWith(catalog)) {
    final server = catalogMcpServerName.replaceAll('-', '_');
    return 'mcp__$server::${toolRef.substring(catalog.length)}';
  }
  const native = 'native.';
  if (toolRef.startsWith(native)) {
    return toolRef.substring(native.length);
  }
  return toolRef;
}

/// OpenCode Chat Completions tools: `teambus.X` → `teammate-bus_X`;
/// `catalog.X` → `teampilot_X`.
///
/// OpenCode keys MCP tools as `<sanitizedServer>_<sanitizedTool>` (keeps
/// hyphens; replaces other non `[A-Za-z0-9_-]` with `_`).
String mapOpencodeMcpToolRef(String toolRef) {
  const teambus = 'teambus.';
  if (toolRef.startsWith(teambus)) {
    return '${teammateBusMcpServerName}_${toolRef.substring(teambus.length)}';
  }
  const catalog = 'catalog.';
  if (toolRef.startsWith(catalog)) {
    return '${catalogMcpServerName}_${toolRef.substring(catalog.length)}';
  }
  const native = 'native.';
  if (toolRef.startsWith(native)) {
    return toolRef.substring(native.length);
  }
  return toolRef;
}

/// Cursor best-effort: short MCP names (`send_message`, not `mcp__…`).
String mapShortMcpToolRef(String toolRef) {
  const teambus = 'teambus.';
  if (toolRef.startsWith(teambus)) {
    return toolRef.substring(teambus.length);
  }
  const catalog = 'catalog.';
  if (toolRef.startsWith(catalog)) {
    return toolRef.substring(catalog.length);
  }
  const native = 'native.';
  if (toolRef.startsWith(native)) {
    return toolRef.substring(native.length);
  }
  return toolRef;
}

/// Resolves [binary] via `which`; `null` when missing or `which` fails.
String? whichOnPath(String binary) {
  try {
    final result = Process.runSync('which', [binary]);
    if (result.exitCode != 0) return null;
    final line = result.stdout.toString().trim().split('\n').first.trim();
    return line.isEmpty ? null : line;
  } on ProcessException {
    return null;
  }
}

Future<bool> bootToPromptStub(CliTestSessionHandle session) async {
  // TODO(L2 / Task 8+): wait for CLI prompt after [dismissBootGates].
  return false;
}

Future<void> dismissBootGatesStub(CliTestSessionHandle session) async {
  // TODO(L2 / Task 8+): dismiss trust / API-key / update modals.
}
