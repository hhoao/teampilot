import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../remote/remote_profile_context.dart';
import '../../remote_cli_locator.dart';
import '../../../ssh/agent_ssh_session_adapter.dart';
import '../../../ssh/ssh_client_factory.dart';
import '../../../ssh/ssh_member_session.dart';

/// Builds remote login primitives for [tool] when the work plane is SSH.
///
/// The profile comes from the home/connection cubits; the session opener wraps
/// the shared SSH member session. Returns null on a local work plane.
AgentSshLoginContext? buildSshLoginContext(
  BuildContext context, {
  required AgentIdentityRef tool,
  required String executable,
}) {
  final profile = remoteSshProfileFromContext(context);
  if (profile == null) return null;
  final factory = context.read<SshClientFactory>();
  return AgentSshLoginContext(
    profile: profile,
    openSession: (SshProfile target) async => AgentSshSessionAdapter(
      await SshMemberSession.open(factory, target),
    ),
    locateExecutable: (session) =>
        DefaultRemoteCliLocator(executable).locate((command) async {
          final result = await session.runWithResult(command);
          return SshCommandResult(
            exitCode: result.exitCode ?? 1,
            stdout: utf8.decode(result.stdout, allowMalformed: true),
            stderr: utf8.decode(result.stderr, allowMalformed: true),
          );
        }),
  );
}
