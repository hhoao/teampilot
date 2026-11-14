import 'package:teampilot/models/agent_identity.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:tp_sshd/tp_sshd.dart' show SSHHostInfo, TpExecCodec;

import '../../../../models/runtime_target.dart';
import '../../../../models/launch_security_policy.dart';
import '../../../../models/ssh_profile.dart';
import '../../../../utils/logging/logger.dart';
import '../../../cli/registry/launch/cli_launch_capability_error.dart';
import '../../../ssh/ssh_member_session.dart';
import '../../../ssh/ssh_run_result.dart';
import 'shell_launch_spec.dart';

/// Mirrors Claude Code `setup.ts` root + bypass check: root is allowed when
/// `IS_SANDBOX=1` (containers / TPU devspaces) or bubblewrap is enabled.
const claudeCodeSandboxEnvKey = 'IS_SANDBOX';
const claudeCodeSandboxEnvValue = '1';

/// Returns `true` for confirmed root, `false` for confirmed non-root, and
/// `null` when the remote identity probe could not be completed.
///
/// Embedded targets ([embeddedTarget]) get their facts from the embedded
/// server's `tp1:` host-info query — the `elevated` flag replaces the raw
/// `id -u` exec probe, which never runs against the embedded server.
Future<bool?> remoteSshRunsAsRoot({
  required SshMemberSession memberSession,
  bool embeddedTarget = false,
}) async {
  if (embeddedTarget) {
    return (await _queryEmbeddedHostInfo(memberSession))?.elevated;
  }
  final result = await _runRemoteUidProbe(memberSession);
  if (result == null) return null;
  if (sshRunFailed(result)) return null;
  final uid = String.fromCharCodes(result.stdout).trim();
  if (!RegExp(r'^[0-9]+$').hasMatch(uid)) return null;
  final parsedUid = int.tryParse(uid);
  if (parsedUid == null) return null;
  return parsedUid == 0;
}

Future<SSHRunResult?> _runRemoteUidProbe(SshMemberSession memberSession) async {
  try {
    return await memberSession.runWithResult('id -u', stderr: false);
  } catch (_) {
    return null;
  }
}

/// Host facts for embedded targets: one `tp1:` host-info query answered by
/// the embedded server itself (no process spawned). Returns `null` when the
/// query failed, was rejected, or returned a malformed payload — callers
/// fail closed on `null`.
Future<SSHHostInfo?> _queryEmbeddedHostInfo(
  SshMemberSession memberSession,
) async {
  try {
    final result = await memberSession.runWithResult(
      TpExecCodec.encodeHostInfoQuery(),
      stderr: false,
    );
    if (sshRunFailed(result)) return null;
    return SSHHostInfo.fromJson(String.fromCharCodes(result.stdout).trim());
  } catch (_) {
    return null;
  }
}

enum RemoteSshDockerStatus {
  confirmedContainer,
  confirmedNonContainer,
  unknown,
}

Future<RemoteSshDockerStatus> remoteSshInDockerContainer({
  required SshMemberSession memberSession,
  bool embeddedTarget = false,
}) async {
  if (embeddedTarget) {
    final info = await _queryEmbeddedHostInfo(memberSession);
    if (info == null) return RemoteSshDockerStatus.unknown;
    return info.inDocker
        ? RemoteSshDockerStatus.confirmedContainer
        : RemoteSshDockerStatus.confirmedNonContainer;
  }
  try {
    final result = await memberSession.runWithResult(
      'test -f /.dockerenv',
      stderr: false,
    );
    if (result.exitSignal != null) return RemoteSshDockerStatus.unknown;
    return switch (result.exitCode) {
      0 => RemoteSshDockerStatus.confirmedContainer,
      1 => RemoteSshDockerStatus.confirmedNonContainer,
      _ => RemoteSshDockerStatus.unknown,
    };
  } catch (_) {
    return RemoteSshDockerStatus.unknown;
  }
}

/// How to reconcile a dangerous security policy with Claude Code `setup.ts` on SSH.
enum RemoteRootSecurityPolicy {
  /// No change (non-root, or safe policy).
  unchanged,

  /// Root with sandbox env: export `IS_SANDBOX=1`, keep the requested policy.
  /// Triggered by container detection or per-target opt-in on bare-metal root.
  injectSandboxEnv,

  /// Root on a non-container host: reject the dangerous launch.
  dropDangerousPolicy,
}

RemoteRootSecurityPolicy resolveRemoteRootSecurityPolicy({
  required LaunchSecurityPolicy securityPolicy,
  required bool runsAsRoot,
  required bool remoteInDocker,
  bool injectRootSandboxEnv = false,
}) {
  if (!securityPolicy.requiresDangerousExecution || !runsAsRoot) {
    return RemoteRootSecurityPolicy.unchanged;
  }
  if (remoteInDocker || injectRootSandboxEnv) {
    return RemoteRootSecurityPolicy.injectSandboxEnv;
  }
  return RemoteRootSecurityPolicy.dropDangerousPolicy;
}

/// Applies Claude Code launch constraints for remote SSH (P3c).
Future<ShellLaunchSpec> applyRemoteSshLaunchConstraints({
  required ShellLaunchSpec spec,
  required RuntimeTarget memberTarget,
  required SshMemberSession? memberSession,
  required SshProfile? profile,
  bool injectRootSandboxEnv = false,
}) async {
  if (!usesSshTransport(memberTarget.kind)) {
    return spec;
  }
  final securityPolicy = spec.launchContext.launchSecurityPolicy;
  if (!securityPolicy.requiresDangerousExecution) return spec;
  if (memberSession == null || profile == null) {
    throw CliLaunchCapabilityException(
      cli: legacyCliOf(spec.launchContext.team.cli),
      contributionKey: 'remote-ssh-security-prerequisites',
      reason:
          'A dangerous SSH launch requires both an active member session and '
          'the resolved SSH profile so the remote security context can be '
          'verified. Refusing to launch with missing SSH prerequisites.',
    );
  }

  final embeddedTarget = profile.embeddedTarget;
  final runsAsRoot = await remoteSshRunsAsRoot(
    memberSession: memberSession,
    embeddedTarget: embeddedTarget,
  );
  if (runsAsRoot == null) {
    throw CliLaunchCapabilityException(
      cli: legacyCliOf(spec.launchContext.team.cli),
      contributionKey: 'remote-ssh-root-security',
      reason: embeddedTarget
          ? 'Unable to determine the remote SSH user identity: the embedded '
                'host-info query failed or returned an invalid payload for a '
                'dangerous full-access launch. Refusing to launch without a '
                'confirmed non-root or sandboxed root environment.'
          : 'Unable to determine the remote SSH user identity: the id -u '
                'probe failed or returned invalid output for a '
                'dangerous full-access launch. Refusing to launch without a '
                'confirmed non-root or sandboxed root environment.',
    );
  }
  final dockerStatus = runsAsRoot
      ? await remoteSshInDockerContainer(
          memberSession: memberSession,
          embeddedTarget: embeddedTarget,
        )
      : RemoteSshDockerStatus.confirmedNonContainer;
  if (dockerStatus == RemoteSshDockerStatus.unknown) {
    throw CliLaunchCapabilityException(
      cli: legacyCliOf(spec.launchContext.team.cli),
      contributionKey: 'remote-ssh-container-security',
      reason: embeddedTarget
          ? 'Unable to determine whether the remote SSH host is a Docker '
                'container: the embedded host-info query failed or returned '
                'an unknown result for a dangerous root launch. Refusing to '
                'launch without confirmed container or non-container '
                'security context.'
          : 'Unable to determine whether the remote SSH host is a Docker '
                'container: '
                'the test -f /.dockerenv probe failed or returned an unknown '
                'result for a dangerous root launch. Refusing to launch '
                'without confirmed container or non-container security '
                'context.',
    );
  }
  final remoteInDocker =
      dockerStatus == RemoteSshDockerStatus.confirmedContainer;
  final policy = resolveRemoteRootSecurityPolicy(
    securityPolicy: securityPolicy,
    runsAsRoot: runsAsRoot,
    remoteInDocker: remoteInDocker,
    injectRootSandboxEnv: injectRootSandboxEnv,
  );

  return switch (policy) {
    RemoteRootSecurityPolicy.unchanged => spec,
    RemoteRootSecurityPolicy.injectSandboxEnv => () {
      final plan = spec.plan;
      final env = Map<String, String>.from(plan.env);
      env[claudeCodeSandboxEnvKey] = claudeCodeSandboxEnvValue;
      final reason = remoteInDocker ? 'container root' : 'target opt-in';
      appLogger.d(
        '[remote-ssh-launch] $reason on ${profile.hostIdentifier}: '
        'injecting $claudeCodeSandboxEnvKey=$claudeCodeSandboxEnvValue',
      );
      return ShellLaunchSpec(
        plan: LaunchPlan(
          env: env,
          resume: plan.resume,
          taskId: plan.taskId,
          cliTeamName: plan.cliTeamName,
          memberConfigDir: plan.memberConfigDir,
          resolvedRoots: plan.resolvedRoots,
          createSessionId: plan.createSessionId,
          resumeSessionId: plan.resumeSessionId,
          nativeSessionIdToPersist: plan.nativeSessionIdToPersist,
          toolValue: plan.toolValue,
          warnings: plan.warnings,
        ),
        launchContext: spec.launchContext,
      );
    }(),
    RemoteRootSecurityPolicy.dropDangerousPolicy =>
      throw CliLaunchCapabilityException(
        cli: legacyCliOf(spec.launchContext.team.cli),
        contributionKey: 'remote-ssh-root-security',
        reason:
            'Dangerous full-access SSH launches as root are unsupported '
            'outside a container or explicit root sandbox. Use a non-root SSH '
            'user, a container with IS_SANDBOX=1, or enable root sandbox env '
            'in SSH target settings.',
      ),
  };
}
