import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import '../../../../../utils/logging/logger.dart';
import '../../../../io/filesystem.dart';
import '../../../../ssh/ssh_client_factory.dart';
import 'apply_plan.dart';
import 'apply_plan_helper_locator.dart';
import 'manifest_remote_plan.dart';
import 'ssh_remote_plan_endpoint.dart';
import 'work_path_projector.dart';
import 'work_plane_applier.dart';
import 'work_plane_script_runner.dart';

/// Applies a staged [LaunchManifest] in one batch (local disk or SSH helper).
class ManifestExecutor {
  const ManifestExecutor({
    this.sshClientFactory,
    this.profileById,
    this.remoteBatchOverride,
    this.serverSideCopyOverride,
    this.remotePlanEndpointFactory,
  });

  final SshClientFactory? sshClientFactory;
  final SshProfile? Function(String profileId)? profileById;

  /// Test seam for non-SFTP filesystems that should still exercise the batch
  /// path; `null` means "detect from [targetFs]".
  @visibleForTesting
  final bool? remoteBatchOverride;

  /// Test seam for [buildApplyPlan]'s same-host server-side copy detection.
  @visibleForTesting
  final bool? serverSideCopyOverride;

  final RemotePlanEndpoint Function(SshProfile profile)?
  remotePlanEndpointFactory;

  Future<void> flush({
    required LaunchManifest manifest,
    required Filesystem targetFs,
    required Filesystem sourceFs,
    String? sshProfileId,
    String? symlinkProjectionRoot,
    String? homeRoot,
  }) async {
    final runner = SshWorkPlaneScriptRunner.tryCreate(
      sshProfileId: sshProfileId,
      sshClientFactory: sshClientFactory,
      profileById: profileById,
    );
    final workRoot = (symlinkProjectionRoot ?? '').trim();
    final home = (homeRoot ?? workRoot).trim();
    final sameHost = identical(sourceFs, targetFs);
    // Source == target is usually cheap (local disk), but an SFTP plane still
    // pays one round-trip per write: the in-process applier took 350-490s for
    // ~380 ops on Android. Flush through the remote helper whenever the work
    // plane is remote, regardless of sameHost.
    final remoteWorkPlane = remoteBatchOverride ?? targetFs.isRemote;
    final useRemoteBatch = runner != null && (!sameHost || remoteWorkPlane);
    if (runner != null && !sameHost && workRoot.isEmpty) {
      throw StateError(
        'off-home SSH manifest flush requires a non-empty work app-data root',
      );
    }

    final effectiveWorkRoot = workRoot.isNotEmpty ? workRoot : home;
    if (effectiveWorkRoot.isEmpty) {
      throw StateError(
        'manifest flush requires a non-empty work app-data root',
      );
    }
    final built = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: targetFs,
      homeRoot: home.isNotEmpty ? home : effectiveWorkRoot,
      workRoot: effectiveWorkRoot,
      serverSideCopyOverride: serverSideCopyOverride,
    );
    var blobCount = 0;
    var blobBytes = 0;
    var inlineBytes = 0;
    for (final op in built.plan.ops) {
      switch (op) {
        case ApplyWriteBlob(:final sha256):
          blobCount += 1;
          blobBytes += (await built.blobs.open(sha256)).length;
        case ApplyTree(:final entries):
          blobCount += entries.length;
          for (final entry in entries) {
            blobBytes += (await built.blobs.open(entry.sha256)).length;
          }
        case ApplyWriteInline(:final content):
          inlineBytes += utf8.encode(content).length;
        default:
          break;
      }
    }
    appLogger.d(
      '[session-launch] apply-plan protocol=${built.plan.protocolVersion} '
      'ops=${built.plan.ops.length} provided=${built.providedLinks} '
      'blobs=$blobCount blobBytes=$blobBytes inlineBytes=$inlineBytes',
    );

    if (useRemoteBatch) {
      final endpoint =
          remotePlanEndpointFactory?.call(runner.profile) ??
          await _defaultRemoteEndpoint(runner);
      final remotePlan = await buildRemoteApplyPlan(
        plan: built.plan,
        blobs: built.blobs,
      );
      final result = await endpoint.execute(
        payload: PlanCanonicalCodec.encode(remotePlan),
        rootIdentity: effectiveWorkRoot,
      );
      if (result.status != ApplyStatus.completed) {
        throw StateError('Remote manifest apply requires recovery');
      }
      appLogger.d(
        '[session-launch] manifest flush via remote helper '
        'ops=${built.plan.ops.length} applied=${result.applied.length}',
      );
      return;
    }

    await WorkPlaneApplier(
      fs: targetFs,
      blobs: built.blobs,
      // The root is read on the plane that owns the bytes; the plan carries its
      // own copy, so the equality check in the applier still means something.
      workRoot: RootedPath.inPlane(
        effectiveWorkRoot,
        addressing: targetFs.addressing,
      ),
    ).apply(built.plan);
  }

  Future<RemotePlanEndpoint> _defaultRemoteEndpoint(
    SshWorkPlaneScriptRunner runner,
  ) async {
    final helper = await ApplyPlanHelperLocator.resolve();
    if (helper == null) {
      throw StateError(
        'ApplyPlan helper is not bundled; set '
        '${ApplyPlanHelperLocator.environmentDirectory}',
      );
    }
    return SshRemotePlanEndpoint(
      transport: SshClientRemotePlanTransport(
        clientFactory: runner.sshClientFactory,
        profile: runner.profile,
      ),
      helper: helper,
    );
  }
}
