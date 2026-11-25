import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

import '../../remote/remote_profile_context.dart';
import '../remote_cli_locator.dart';
import '../../ssh/agent_ssh_session_adapter.dart';
import '../../ssh/ssh_client_factory.dart';
import '../../ssh/ssh_member_session.dart';

/// App wiring for Antigravity's SSH login dialog.
///
/// The dialog itself is package-owned; this resolves the current remote profile
/// and opens a PTY session for it. Returns null on a local work plane so the
/// package host falls back to its local login dialog.
Widget? buildAntigravityRemoteLogin(
  BuildContext context, {
  required AppProviderConfig provider,
  required String executable,
  required AntigravityLoginLabels labels,
}) {
  final profile = remoteSshProfileFromContext(context);
  if (profile == null) return null;
  final factory = context.read<SshClientFactory>();
  return AntigravityRemoteLoginDialog(
    provider: provider,
    executable: executable,
    profile: profile,
    openSession: (SshProfile target) async => AgentSshSessionAdapter(
      await SshMemberSession.open(factory, target),
    ),
    locateExecutable: (session) =>
        const DefaultRemoteCliLocator('agy').locate((command) async {
          final result = await session.runWithResult(command);
          return SshCommandResult(
            exitCode: result.exitCode ?? 1,
            stdout: utf8.decode(result.stdout, allowMalformed: true),
            stderr: utf8.decode(result.stderr, allowMalformed: true),
          );
        }),
    labels: labels,
  );
}
