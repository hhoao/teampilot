import '../../models/install_job/install_job_key.dart';
import '../../models/install_job/install_job_scope.dart';
import '../cli/claude/capabilities/acp_adapter_installer.dart';
import '../cli/codex/capabilities/acp_adapter_installer.dart';

abstract final class InstallJobKeys {
  static InstallJobKey cli(String cliValue, {required InstallJobScope scope}) =>
      InstallJobKey(
        kind: InstallJobKind.cliExecutable,
        target: cliValue,
        scope: scope,
      );

  /// Separate ACP adapter install (npm or binary archive; not a [AgentIdentityRef]).
  static InstallJobKey acpAdapter(
    String target, {
    InstallJobScope scope = const InstallJobScopeLocal(),
  }) => InstallJobKey(
    kind: InstallJobKind.cliExecutable,
    target: target,
    scope: scope,
  );

  /// Claude ACP adapter npm install (not a [AgentIdentityRef]).
  static InstallJobKey claudeAcpAdapter({
    InstallJobScope scope = const InstallJobScopeLocal(),
  }) => InstallJobKey(
    kind: InstallJobKind.cliExecutable,
    target: ClaudeAcpAdapterInstaller.jobTarget,
    scope: scope,
  );

  /// Codex ACP adapter npm install (not a [AgentIdentityRef]).
  static InstallJobKey codexAcpAdapter({
    InstallJobScope scope = const InstallJobScopeLocal(),
  }) => InstallJobKey(
    kind: InstallJobKind.cliExecutable,
    target: CodexAcpAdapterInstaller.jobTarget,
    scope: scope,
  );

  static InstallJobKey toolchain(
    String toolId, {
    required InstallJobScope scope,
  }) => InstallJobKey(
    kind: InstallJobKind.toolchain,
    target: toolId,
    scope: scope,
  );

  static InstallJobKey skill(String skillId) =>
      InstallJobKey(kind: InstallJobKind.packAcquire, target: 'skill:$skillId');

  static InstallJobKey plugin(String pluginId) => InstallJobKey(
    kind: InstallJobKind.packAcquire,
    target: 'plugin:$pluginId',
  );

  static InstallJobKey extension(String extId) => InstallJobKey(
    kind: InstallJobKind.packAcquire,
    target: 'extension:$extId',
  );

  static InstallJobKey hubTeam(String hubKey) =>
      InstallJobKey(kind: InstallJobKind.hubClone, target: 'team:$hubKey');

  static InstallJobKey hubExpert(String hubKey) =>
      InstallJobKey(kind: InstallJobKind.hubClone, target: 'expert:$hubKey');

  static InstallJobKey fileImport(String workspaceId, String planHash) =>
      InstallJobKey(
        kind: InstallJobKind.fileTreeImport,
        target: '$workspaceId:$planHash',
      );

  static InstallJobKey appUpdate(String version) =>
      InstallJobKey(kind: InstallJobKind.appUpdate, target: version);
}
