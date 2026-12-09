import 'package:flutter/widgets.dart' show IconData;

import '../acp/acp_agent_translator.dart';
import '../agent_capability.dart';

/// Credential source injected at construction (tests pass fakes; production
/// wires the credential store). Returning null means "no key configured" and
/// the ACP env simply omits it.
typedef AcpCredentialSource = String? Function();

/// Declares how a CLI is launched as an ACP agent.
///
/// Each ACP-capable CLI exposes: the argv candidates to probe (preference
/// order — the runtime tries the first, falls back on failure), its
/// per-agent translator, and the isolated environment for the agent process.
/// Marker for an ACP agent that appends `usage_update` samples to the per-seat
/// ACP usage JSONL sink. Call sites read this instead of comparing CLI ids.
abstract interface class AcpUsageLogCapability implements AgentCapability {}

/// Marks ACP execution that is composed through the package seat runtime.
abstract interface class PackageAcpExecutionCapability
    implements AgentCapability {}

enum AcpCopyStyle { standard, claudeAdapter, codexAdapter, antigravityAdapter }

/// Optional ACP copy parameters for shared authentication guidance.
abstract interface class AcpCopyStyleCapability implements AgentCapability {
  AcpCopyStyle get copyStyle;

  /// Product name used by the shared sign-in guidance, when more specific.
  String? get loginMethodName;
}

/// Package-owned copy for CLIs that support the root sandbox environment.
abstract interface class RootSandboxEnvCopyCapability
    implements AgentCapability {
  String get rootSandboxEnvSubtitleKey;
  String get rootSandboxEnvConfirmBodyKey;
}

/// One session mode the agent package expects its adapter to advertise.
///
/// ACP only reports modes in the `session/new|load|resume` response, so the
/// landing surface cannot show the agent's own list before the session opens.
/// Packages declare the list here instead; the runtime resolves a pick against
/// the real `availableModes` after the session opens and drops it when absent,
/// so a stale entry never blocks a launch.
final class AcpModeDescriptor {
  const AcpModeDescriptor({
    required this.id,
    required this.nameKey,
    this.descriptionKey,
    this.requiresFullAccess = false,
  });

  /// Mode id sent to `session/set_mode`.
  final String id;

  /// Agent-owned translation key (`<agent>.<key>`) resolved by `l10n`.
  final String nameKey;

  /// Optional agent-owned key for the one-line description.
  final String? descriptionKey;

  /// Only offered when the launch security policy is full access.
  ///
  /// Claude's adapter hides `bypassPermissions` unless it was launched with
  /// its own bypass flag, which is exactly what full access passes.
  final bool requiresFullAccess;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpModeDescriptor &&
          id == other.id &&
          nameKey == other.nameKey &&
          descriptionKey == other.descriptionKey &&
          requiresFullAccess == other.requiresFullAccess;

  @override
  int get hashCode =>
      Object.hash(id, nameKey, descriptionKey, requiresFullAccess);
}

/// Presentation metadata for the mode ids the agent reports.
///
/// ACP sends mode ids without labels, so packages supply the display names,
/// hints and the full-access gate for **ids the agent actually advertises**.
/// Before the probe answers (for example while the seat is not signed in yet)
/// landing may show this table as a preview of the adapter's contract; attach
/// drops any mode the live agent does not advertise, so the preview can never
/// change a running seat.
abstract interface class AcpModeCatalogCapability implements AgentCapability {
  /// Declared modes in display order.
  List<AcpModeDescriptor> get declaredModes;
}

/// [declared] minus the entries the current launch policy cannot reach.
List<AcpModeDescriptor> visibleDeclaredModes(
  List<AcpModeDescriptor> declared, {
  required bool fullAccess,
}) => [
  for (final mode in declared)
    if (fullAccess || !mode.requiresFullAccess) mode,
];

/// One choice inside an [AcpConfigOptionDescriptor] select.
final class AcpConfigChoiceDescriptor {
  const AcpConfigChoiceDescriptor({
    required this.value,
    required this.name,
    this.description,
  });

  final String value;
  final String name;
  final String? description;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpConfigChoiceDescriptor &&
          value == other.value &&
          name == other.name &&
          description == other.description;

  @override
  int get hashCode => Object.hash(value, name, description);
}

/// A session config option the agent can describe before a session exists.
///
/// ACP only reports `configOptions` in the `session/new` answer, so a landing
/// surface has nothing to render. Agents that already probe a throwaway session
/// (CodeBuddy fetches its model catalog that way) can cache the same answer and
/// expose it here; the pick is applied with `session/set_config_option` once
/// the real session opens, and dropped when the agent does not offer it.
final class AcpConfigOptionDescriptor {
  const AcpConfigOptionDescriptor({
    required this.id,
    required this.name,
    required this.isBoolean,
    this.category,
    this.currentValue,
    this.currentBoolean,
    this.choices = const [],
    this.defaultValue,
    this.icon,
    this.nameKey,
    this.choiceNameKeys = const {},
  });

  /// `session/set_config_option` id.
  final String id;
  final String name;

  /// Localization key for [name], when the package owns the label.
  ///
  /// The client resolves it through the app translations and falls back to
  /// [name] (the agent's own English label) when the key is missing.
  final String? nameKey;

  /// Localization keys for choice values, when the package owns the label.
  ///
  /// Keyed by wire value so the client can label a choice even when the cached
  /// descriptor does not carry its full option list.
  final Map<String, String> choiceNameKeys;

  /// ACP's semantic hint (`mode`, `model`, `thought_level`, or a custom name).
  final String? category;

  /// True for an on/off switch; false for a select.
  final bool isBoolean;
  final String? currentValue;
  final bool? currentBoolean;
  final List<AcpConfigChoiceDescriptor> choices;

  /// Wire value the package recommends when the operator has not picked one.
  ///
  /// Select options use a choice value; booleans use `'true'` / `'false'`. The
  /// landing surface preselects it and sends it with the launch, so a new
  /// session starts from the package's default rather than the agent's own.
  /// Null keeps whatever the agent advertises as current.
  final String? defaultValue;

  /// Row icon for the menu.
  ///
  /// Only the package knows what its custom categories mean (sandbox,
  /// multitask, …); the client falls back to a per-category icon for ACP's
  /// reserved names, so this is null for those.
  final IconData? icon;

  /// Copy with a different [defaultValue] (or [icon]).
  ///
  /// Used when the agent's own `session/new` descriptor lacks a package
  /// preference: the landing surface fills it from
  /// [AcpPreferenceDefaultsCapability] so the row it shows and the value the
  /// launch applies agree.
  AcpConfigOptionDescriptor copyWith({
    String? defaultValue,
    IconData? icon,
    String? nameKey,
    Map<String, String>? choiceNameKeys,
  }) {
    return AcpConfigOptionDescriptor(
      id: id,
      name: name,
      category: category,
      isBoolean: isBoolean,
      currentValue: currentValue,
      currentBoolean: currentBoolean,
      choices: choices,
      defaultValue: defaultValue ?? this.defaultValue,
      icon: icon ?? this.icon,
      nameKey: nameKey ?? this.nameKey,
      choiceNameKeys: choiceNameKeys ?? this.choiceNameKeys,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AcpConfigOptionDescriptor &&
          id == other.id &&
          name == other.name &&
          category == other.category &&
          isBoolean == other.isBoolean &&
          currentValue == other.currentValue &&
          currentBoolean == other.currentBoolean &&
          defaultValue == other.defaultValue &&
          icon == other.icon &&
          _sameChoices(choices, other.choices);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    category,
    isBoolean,
    currentValue,
    currentBoolean,
    defaultValue,
    icon,
    Object.hashAll(choices),
  );

  static bool _sameChoices(
    List<AcpConfigChoiceDescriptor> a,
    List<AcpConfigChoiceDescriptor> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Cached session config options for a provider, available before a session.
///
/// Optional: an agent that cannot describe its options ahead of time returns
/// null and the landing surface simply shows no rows.
abstract interface class AcpConfigOptionCatalogCapability
    implements AgentCapability {
  /// Descriptors for [providerId], or null when the agent has not been probed.
  ///
  /// Null is distinct from an empty list: "not known yet" must not render as
  /// "this agent offers nothing".
  List<AcpConfigOptionDescriptor>? declaredConfigOptions(String providerId);
}

/// Package-preferred initial values for ACP's reserved config categories.
///
/// The client persists what the operator picks, but a brand-new seat (and any
/// row written before that preference existed) has no stored value. This table
/// supplies the package's product default instead of leaving the agent's own
/// default in charge, and it is only applied when the agent still advertises
/// the value.
///
/// Keys are ACP's reserved category names (`mode`, `model_config`,
/// `thought_level`, …); values are the wire value for that category's option
/// (`session/set_mode` id for `mode`, a choice value otherwise, `'true'` /
/// `'false'` for switches).
abstract interface class AcpPreferenceDefaultsCapability
    implements AgentCapability {
  Map<String, String> get preferredAcpValues;
}

/// One package default under the launch policy, or null when the policy must
/// not pre-apply it.
///
/// A seat whose persisted policy is `ask` must keep asking; a product default
/// may fill thinking level or other options, but it must not silently grant
/// the bypass `mode`.
String? visibleAcpDefaultValue(
  String? category,
  String? value, {
  required bool fullAccess,
}) => fullAccess || category != 'mode' ? value : null;

/// [preferred] minus the `mode` default unless the seat runs full access.
///
/// See [visibleAcpDefaultValue] for the rule.
Map<String, String> visibleAcpPreferenceDefaults(
  Map<String, String> preferred, {
  required bool fullAccess,
}) {
  if (fullAccess) return preferred;
  final visible = <String, String>{};
  for (final entry in preferred.entries) {
    final value = visibleAcpDefaultValue(
      entry.key,
      entry.value,
      fullAccess: fullAccess,
    );
    if (value != null) visible[entry.key] = value;
  }
  return visible;
}

/// Optional override of the throwaway `session/new` probe handshake.
///
/// The probe normally speaks the same entry point a real seat uses (the first
/// [AcpCapability.launchArgCandidates]) and the same environment, pointed at a
/// scratch home. A CLI that needs a different entry point or extra env for a
/// bare handshake implements this on the same capability object.
abstract interface class AcpProbeCapability implements AgentCapability {
  /// Argv for the throwaway `session/new` probe.
  List<String> probeArgv(String executable);

  /// Environment for the throwaway `session/new` probe.
  Map<String, String> probeEnvironment({
    required String probeDir,
    required Map<String, String> baseEnv,
  });
}

abstract interface class AcpCapability implements AgentCapability {
  /// Maximum time allowed for the ACP startup handshake.
  Duration get startupTimeout => const Duration(seconds: 30);

  /// Binary that speaks ACP on stdio. Gemini returns [cliExecutable].
  String agentExecutable(String cliExecutable);

  /// Full argv candidates (executable + one ACP flag each), probe order.
  List<List<String>> launchArgCandidates(String executable);

  /// Per-agent absorption of ACP protocol quirks.
  AcpAgentTranslator get translator;

  /// ACP `authenticate` methodId after initialize, or null to skip.
  String? get authenticateMethodId;

  /// Spawn-time authenticate method. Default: [authenticateMethodId].
  ///
  /// Cursor returns null when isolated-home `auth.json` already has tokens.
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      authenticateMethodId;

  /// Whether `session/new` should include TeamPilot MCP servers.
  ///
  /// Isolated-home `mcp.json` is still staged for every CLI. Cursor ACP
  /// returns "Failed to initialize session services" when the same HTTP
  /// servers are also forwarded on `session/new`.
  bool get forwardSessionNewMcpServers => true;

  /// Whether `session/new` / `session/load` / `session/resume` may carry
  /// `additionalDirectories`.
  ///
  /// Grok rejects the field outright ("a session works only in its cwd"), even
  /// though it is part of the ACP request schema. CLIs with that restriction
  /// must declare `false`; the runtime then drops every extra directory from
  /// the protocol request. Grok still reads shared skills from its isolated
  /// `$GROK_HOME`, so nothing is lost by omitting them here.
  bool get supportsAdditionalDirectories => true;

  /// Whether an *already open* session tolerates an in-place `session/load`
  /// (the history-reconciliation replay on the live connection).
  ///
  /// Qoder 1.1.81 retires the active session when it receives `session/load`
  /// for it ("session already open (state=active)" → session retired), so
  /// every later `session/prompt` fails with "Session not found". CLIs with
  /// that behavior must declare `false`; the runtime then skips protocol
  /// history replays entirely.
  bool get supportsInPlaceSessionLoad => true;

  /// Extra spawn env needed once the agent-status plugin is staged for this
  /// seat. Empty for every CLI that needs nothing; callers gate on "agent
  /// status staged", never on the CLI identity.
  Map<String, String> get agentStatusEnvironment;

  /// Extra `session/new` `_meta` (for example Claude mixed-seat
  /// `disallowedTools` / `allowedTools`). Default empty.
  Map<String, Object?> sessionNewMeta(Map<String, String> env) => const {};

  /// Env for the agent process: [baseEnv] preserved plus isolated config
  /// dir, injected credentials, and surface identification.
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv,
  });
}
