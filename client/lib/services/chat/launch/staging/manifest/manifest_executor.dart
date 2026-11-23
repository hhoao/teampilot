import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../../../utils/logging/logger.dart';
import '../../../../io/filesystem.dart';
import '../../../../ssh/ssh_client_factory.dart';
import 'apply_plan.dart';
import 'apply_plan_ssh_compiler.dart';
import 'manifest_ssh_flush_plan.dart';
import 'work_path_projector.dart';
import 'work_plane_applier.dart';
import 'work_plane_script_runner.dart';

/// Applies a staged [LaunchManifest] in one batch (local disk or SSH script).
class ManifestExecutor {
  const ManifestExecutor({
    this.sshClientFactory,
    this.profileById,
    this.remoteBatchOverride,
    this.serverSideCopyOverride,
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
    // ~380 ops on Android. Flush through the single-script remote batch
    // whenever the work plane is remote, regardless of sameHost.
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
      final payload = await compileApplyPlanForSsh(
        plan: built.plan,
        blobs: built.blobs,
      );
      appLogger.d(
        '[session-launch] manifest flush via ssh '
        'ops=${built.plan.ops.length}',
      );
      var scriptEpochs = 0;
      var tarEpochs = 0;
      var stdinBytes = 0;
      if (payload.script case final script?) {
        scriptEpochs = 1;
        stdinBytes += utf8.encode(script).length;
        await runner.runScript(script, operation: 'Launch manifest apply');
      }
      if (payload.gzipTar case final gzipTar?) {
        tarEpochs = 1;
        stdinBytes += gzipTar.length;
        await runner.runStdinCommand(
          command: payload.extractCommand!,
          stdin: gzipTar,
          operation: 'Launch overlay extract',
        );
      }
      appLogger.d(
        '[session-launch] manifest flush via ssh '
        'ops=${built.plan.ops.length} epochs=${scriptEpochs + tarEpochs} '
        'scriptEpochs=$scriptEpochs tarEpochs=$tarEpochs stdinBytes=$stdinBytes',
      );
      return;
    }

    await WorkPlaneApplier(
      fs: targetFs,
      blobs: built.blobs,
      workRoot: effectiveWorkRoot,
    ).apply(built.plan);
  }

  @visibleForTesting
  static String debugBuildApplyScript(LaunchManifest manifest) =>
      buildMutationApplyScript(manifest);
}
