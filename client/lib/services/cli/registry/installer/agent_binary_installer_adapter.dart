import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'binary_archive_installer.dart';

/// App adapter for [AgentBinaryArchiveInstaller].
final class AgentBinaryArchiveInstallerAdapter
    implements AgentBinaryArchiveInstaller {
  const AgentBinaryArchiveInstallerAdapter(this.installer);

  final BinaryArchiveInstaller installer;

  @override
  Future<String> install({
    required Uri archiveUri,
    required String sha256,
    required String destDir,
    required String executableName,
    List<String> extraExecutables = const [],
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) => installer.install(
    archiveUri: archiveUri,
    sha256: sha256,
    destDir: destDir,
    executableName: executableName,
    extraExecutables: extraExecutables,
    onProgress: onProgress,
    isCancelled: isCancelled,
  );
}
