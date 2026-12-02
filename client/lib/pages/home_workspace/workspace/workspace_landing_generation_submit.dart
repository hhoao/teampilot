import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';

import '../../../cubits/ai_feature_settings_cubit.dart';
import '../../../cubits/app_provider_cubit.dart';
import '../../../cubits/chat_cubit.dart';
import '../../../cubits/cli_presets_cubit.dart';
import '../../../cubits/worktree_cubit.dart';
import '../../../models/landing_launch_context.dart';
import '../../../cubits/workbench/workbench_cubit.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/ai_feature_setting.dart';
import '../../../models/simple_launch_identity.dart';
import '../../../models/workspace.dart';
import '../../../models/worktree_launch_status.dart';
import '../../../services/ai_generation/ai_feature_setting_resolver.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../../services/chat/team_generation/team_generation_coordinator.dart';
import '../../../services/git/auto_worktree_launch.dart';
import '../../../services/git/auto_worktree_plan.dart';
import '../../../services/git/git_worktree_service.dart';
import '../../../services/workspace/workspace_tools_scope.dart';
import '../../../utils/logging/logger.dart';

/// Generation-mode landing submit: preflight → create job → open the visible
/// purpose-tagged builder session.
///
/// Returns true when the builder opened (the landing input clears only then;
/// on preflight failure the text is preserved and the localized error shows).
Future<bool> submitWorkspaceLandingGeneration(
  BuildContext context,
  Workspace workspace, {
  required LandingLaunchContext launch,
  required String message,
  String? workingDirectory,
  AutoWorktreePlan? autoWorktree,
  bool autoCreateWorktree = false,
  @visibleForTesting
  Future<WorktreeAddLog> Function(AutoWorktreePlan plan)? worktreeAdd,
}) async {
  final trimmed = message.trim();
  if (trimmed.isEmpty) return false;

  final coordinator = context.read<TeamGenerationCoordinator?>();
  if (coordinator == null) {
    appLogger.w(
      '[team-generation] landing submit rejected: coordinator not wired',
    );
    context.read<ChatCubit>().failSessionConnect(
      'pending',
      context.l10n.team.generateErrorUnavailable,
    );
    return false;
  }

  final generatorSetting = context
      .read<AiFeatureSettingsCubit>()
      .state
      .settingFor(AiFeatureId.teamGenerate);
  final appProviders = context.read<AppProviderCubit>().state;
  final registry = AgentCatalogScope.of(context);
  final presets = context.read<CliPresetsCubit>().state.presets;
  final generatorConfigured = aiFeatureIsConfigured(
    stored: generatorSetting,
    registry: registry,
    appProviders: appProviders,
    globalPresets: presets,
  );
  final resolvedGenerator = generatorConfigured
      ? resolveAiFeatureSetting(
          stored: generatorSetting,
          appProviders: appProviders,
          registry: registry,
          globalPresets: presets,
        )
      : null;

  String? paintedSessionId;
  ChatCubit? paintedChat;
  Future<bool> Function(String builderSessionId)? beforeRuntime;
  var gateProceed = true;
  if (autoWorktree != null || autoCreateWorktree) {
    final chatCubit = context.read<ChatCubit>();
    paintedChat = chatCubit;
    WorktreeCubit? worktreeCubit;
    try {
      worktreeCubit = context.read<WorktreeCubit>();
    } on ProviderNotFoundException {
      worktreeCubit = null;
    }
    final tools = WorkspaceToolsScope.maybeOf(context)?.tools;
    final git = tools == null
        ? null
        : GitWorktreeService.forContext(tools.context);
    final l10n = context.l10n;
    final capturedWorktree = worktreeCubit;
    final capturedPlan = autoWorktree;
    beforeRuntime = (builderSessionId) async {
      paintedSessionId = builderSessionId;
      chatCubit.beginPendingLandingPrompt(
        sessionId: builderSessionId,
        text: trimmed,
      );
      return chatCubit.withCancellableOperatorDelivery(builderSessionId, (
        cancelled,
      ) async {
        final gate = await runAutoWorktreeBeforeLaunch(
          enabled: true,
          plan: autoWorktree,
          fallbackDirectory: workingDirectory,
          add:
              worktreeAdd ??
              (plan) {
                final service = git;
                if (service == null) {
                  return Future.value(
                    const WorktreeAddLog(
                      ok: false,
                      log: 'git executable not found on PATH',
                    ),
                  );
                }
                return service.addLogged(
                  plan.mainRepoPath,
                  plan.worktreePath,
                  branch: plan.branch,
                  baseRef: plan.baseOid,
                );
              },
          onStatus: (phase, log) {
            switch (phase) {
              case WorktreeLaunchPhase.creating:
                chatCubit.beginWorktreeLaunch(builderSessionId);
              case WorktreeLaunchPhase.created:
                chatCubit.completeWorktreeLaunch(builderSessionId, log: log);
              case WorktreeLaunchPhase.failed:
                chatCubit.failWorktreeLaunch(
                  builderSessionId,
                  log: log.isEmpty
                      ? l10n.worktree.createFailed(
                          error: 'missing main worktree HEAD',
                        )
                      : log,
                );
            }
          },
          cancelled: cancelled,
          onCreated: capturedWorktree == null || capturedPlan == null
              ? null
              : () async {
                  await capturedWorktree.load(
                    capturedPlan.mainRepoPath,
                    force: true,
                  );
                  capturedWorktree.setCurrentWorktree(
                    capturedPlan.worktreePath,
                  );
                },
        );
        final released = await releaseDeferredConnectAfterAutoWorktreeGate(
          gate: gate,
          sessionId: builderSessionId,
          enqueue: chatCubit.enqueueDeferredCreateConnect,
          discard: chatCubit.discardDeferredCreateConnect,
        );
        gateProceed = released;
        return released;
      });
    };
  }

  final preflight = await coordinator.preflight(
    workspace: workspace,
    originalPrompt: trimmed,
    generatorCli: resolvedGenerator?.cli,
  );
  if (preflight.issues.isNotEmpty) {
    if (context.mounted) {
      showWorkspaceLandingGenerationPreflight(context, preflight.issues);
    }
    return false;
  }

  final generatorIdentity = SimpleLaunchIdentity.resolve(
    cli: resolvedGenerator!.cli,
    provider: resolvedGenerator.providerId,
    model: resolvedGenerator.model,
    effort: resolvedGenerator.effort,
    expertKey: 'teampilot/builtin/team-builder',
    presetId: resolvedGenerator.activePresetId,
  );

  try {
    final result = await coordinator.start(
      workspace: workspace,
      originalPrompt: trimmed,
      generatorIdentity: generatorIdentity,
      projectFolderPath: launch.projectFolderPath ?? workspace.firstFolderPath,
      workingDirectoryPath:
          autoWorktree?.worktreePath ??
          workingDirectory ??
          launch.workingDirectoryPath ??
          workspace.firstFolderPath,
      folderIds: [for (final f in workspace.folders) f.path],
      targetIds: [for (final f in workspace.folders) f.targetId],
      beforeRuntime: beforeRuntime,
    );
    if (!gateProceed) return false;
    if (context.mounted) {
      context.read<WorkbenchCubit>().openSession(
        workspace.workspaceId,
        result.builderSessionId,
      );
    }
    return true;
  } on Object catch (error, stackTrace) {
    ChatCubit? chatCubit;
    String? userMessage;
    if (context.mounted) {
      chatCubit = context.read<ChatCubit>();
      userMessage = context.l10n.team.generateErrorStartFailed;
    }
    reportTeamGenerationStartFailure(
      chatCubit: chatCubit,
      userMessage: userMessage,
      sessionId: error is TeamGenerationStartException
          ? error.builderSessionId
          : 'pending',
      error: error,
      stackTrace: stackTrace,
    );
    return false;
  } finally {
    final sessionId = paintedSessionId;
    final chat = paintedChat;
    // The gate never persisted a replacement prompt. Keep the bubble so a
    // stopped or failed add does not drop the only copy of the text.
    if (gateProceed && sessionId != null && chat != null) {
      chat.clearPendingLandingPrompt(sessionId);
    }
  }
}

typedef TeamGenerationDiagnosticLogger =
    void Function(Object error, StackTrace stackTrace);

void reportTeamGenerationStartFailure({
  required ChatCubit? chatCubit,
  required String? userMessage,
  String sessionId = 'pending',
  required Object error,
  required StackTrace stackTrace,
  TeamGenerationDiagnosticLogger? diagnosticLogger,
}) {
  (diagnosticLogger ?? _logTeamGenerationStartFailure)(error, stackTrace);
  if (chatCubit == null || userMessage == null) return;
  chatCubit.failSessionConnect(sessionId, userMessage);
}

void _logTeamGenerationStartFailure(Object error, StackTrace stackTrace) {
  appLogger.e(
    '[team-generation] landing start failed',
    error: error,
    stackTrace: stackTrace,
  );
}

/// Localized preflight surface shown above the landing input on issues.
void showWorkspaceLandingGenerationPreflight(
  BuildContext context,
  List<TeamGenerationPreflightIssue> issues,
) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      content: Text(
        issues
            .map(
              (issue) =>
                  teamGenerationPreflightIssueMessage(context.l10n, issue.code),
            )
            .join('\n'),
      ),
    ),
  );
}

String teamGenerationPreflightIssueMessage(
  AppLocalizations l10n,
  String code,
) => switch (code) {
  'description_required' => l10n.team.generateErrorDescriptionRequired,
  'generator_not_configured' => l10n.team.generateErrorAiNotConfigured,
  'model_pool_empty' => l10n.team.generateErrorPoolEmpty,
  'generator_launch_unsupported' ||
  'generator_session_unsupported' ||
  'generator_skill_unsupported' ||
  'generator_mcp_unsupported' ||
  'pool_launch_unsupported' ||
  'pool_session_unsupported' => l10n.team.generateErrorGeneratorUnsupported,
  'native_pool_cli_mismatch' ||
  'native_team_unsupported' => l10n.team.generateErrorNativeUnsupported,
  _ => l10n.team.generateErrorStartFailed,
};
