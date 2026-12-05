import 'package:flutter_pty_new/flutter_pty_new.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../models/connection_mode.dart';
import '../../models/launch_target.dart';
import '../../repositories/ssh_credential_store.dart';
import '../../repositories/ssh_known_host_repository.dart';
import '../../repositories/ssh_profile_repository.dart';
import '../host/remote_command_codec.dart';
import '../ssh/ssh_member_session.dart';
import '../chat/runtime/pty/local_pty_transport.dart';
import '../ssh/ssh_client_factory.dart';
import '../chat/runtime/pty/ssh_pty_transport.dart';
import 'terminal_transport.dart';

typedef PtyStarter =
    Future<TerminalTransport> Function(
      String executable, {
      required List<String> arguments,
      required String workingDirectory,
      required int columns,
      required int rows,
      Map<String, String>? environment,
    });

typedef SshTransportStarter =
    Future<TerminalTransport> Function({
      required SshMemberSession memberSession,
      required String command,
      required int columns,
      required int rows,
    });

class TerminalTransportFactory {
  TerminalTransportFactory({
    required SshProfileRepository sshProfileRepository,
    required SshCredentialStore sshCredentialStore,
    required SshKnownHostRepository sshKnownHostRepository,
    SshClientFactory? sshClientFactory,
    PtyStarter? ptyStarter,
    SshTransportStarter? sshStarter,
  }) : _sshProfileRepository = sshProfileRepository,
       sshClientFactory =
           sshClientFactory ??
           SshClientFactory(
             credentialStore: sshCredentialStore,
             knownHostRepository: sshKnownHostRepository,
           ),
       _ptyStarter = ptyStarter ?? _defaultPtyStarter,
       _sshStarter = sshStarter ?? _defaultSshStarter;

  final SshProfileRepository _sshProfileRepository;
  final SshClientFactory sshClientFactory;
  final PtyStarter _ptyStarter;
  final SshTransportStarter _sshStarter;

  static Future<TerminalTransport> _defaultPtyStarter(
    String executable, {
    required List<String> arguments,
    required String workingDirectory,
    required int columns,
    required int rows,
    Map<String, String>? environment,
  }) async {
    final pty = Pty.start(
      CliSpawnPath(environment: environment).resolve(executable),
      arguments: arguments,
      workingDirectory: workingDirectory,
      columns: columns,
      rows: rows,
      environment: environment,
    );
    return LocalPtyTransport(pty);
  }

  static Future<TerminalTransport> _defaultSshStarter({
    required SshMemberSession memberSession,
    required String command,
    required int columns,
    required int rows,
  }) {
    return SshPtyTransport.start(
      memberSession: memberSession,
      command: command,
      columns: columns,
      rows: rows,
    );
  }

  ConnectionMode resolveConnectionMode(ConnectionMode? preferred) {
    return preferred ?? ConnectionMode.localPty;
  }

  Future<TerminalTransport> startTransport(
    LaunchTarget target, {
    required List<String> arguments,
    required int columns,
    required int rows,
    required SshMemberSession? memberSession,
  }) async {
    switch (target.connectionMode) {
      case ConnectionMode.localPty:
        return _ptyStarter(
          target.executable,
          arguments: arguments,
          workingDirectory: target.workingDirectory,
          columns: columns,
          rows: rows,
          environment: target.environment.isNotEmpty
              ? target.environment
              : null,
        );
      case ConnectionMode.ssh:
        final profile = await _sshProfileRepository.findById(
          target.sshProfileId,
        );
        if (profile == null) {
          throw StateError('SSH profile not found: ${target.sshProfileId}');
        }
        if (memberSession == null) {
          throw StateError(
            'SSH transport requires a member session plane connection',
          );
        }
        final remoteEnvironment = target.remoteEnvironment;
        final spec = RemoteCommandSpec(
          argv: [target.remoteExecutable, ...arguments],
          cwd: target.remoteWorkingDirectory.isEmpty
              ? null
              : target.remoteWorkingDirectory,
          env: remoteEnvironment.isNotEmpty ? remoteEnvironment : null,
        );
        final command = profile.embeddedTarget
            ? const RemoteCommandCodec().encodeEmbedded(spec)
            : const RemoteCommandCodec().encodeLegacy(
                spec,
                useLoginShell: target.useLoginShell,
              );
        return _sshStarter(
          memberSession: memberSession,
          command: command,
          columns: columns,
          rows: rows,
        );
    }
  }
}
