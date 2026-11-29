import '../extension_settings_hook.dart';
import '../host/host_execution_environment.dart';
import '../launch/session_home_paths.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../prompt/prompt_path_delegate.dart';

abstract interface class SessionHomeDelegate
    implements SessionHomePaths, PromptPathDelegate {
  Future<Map<String, Object?>> readMetadataFile(
    String path,
    Map<String, Object?> defaults,
  );
  Future<void> writeJsonIfChanged(String path, Map<String, Object?> value);
  Future<Map<String, Object?>> metadataWithTrustedProjects({
    required String metadataPath,
    required Map<String, Object?> defaultMetadata,
    required Map<String, Object?> defaultProjectConfig,
    required Iterable<String> directories,
  });
  Future<bool> trustedProjectsAlreadyCurrent(
    String metadataPath,
    Iterable<String> directories, {
    required Map<String, Object?> defaultMetadata,
  });
  Future<Map<String, Object?>> readSettingsFile(String path);
  Future<void> writeSettingsFile(
    String path,
    Map<String, Object?> settings, {
    String? memberToolDir,
    required String tool,
    String? teamId,
    String? workspaceId,
  });
  Future<Map<String, Object?>> applyExtensionSettings(
    Map<String, Object?> settings,
    String? memberToolDir, {
    required String tool,
    String? teamId,
    String? workspaceId,
  });
  Future<List<ExtensionSettingsHook>> extensionSettingsHooks(
    String? memberToolDir, {
    required String tool,
    String? teamId,
    String? workspaceId,
  });
  Future<Map<String, Object?>> maybeApplyTeamLeadHooks(
    Map<String, Object?> settings,
    TeamMemberConfig member,
    String memberToolDir, {
    required bool forceTeamLeadDelegateMode,
  });
  Future<String?> resolveTeamLeadDelegateHookCommand(
    TeamMemberConfig member,
    String memberToolDir, {
    required bool forceTeamLeadDelegateMode,
  });
  Future<String?> resolveTeamLeadSelfHookCommand(
    TeamMemberConfig member,
    String memberToolDir,
  );
  HostExecutionEnvironment hostEnvironmentForProvision();
}
