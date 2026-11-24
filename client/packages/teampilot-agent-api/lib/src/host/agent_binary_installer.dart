/// Downloads and installs a pinned binary archive into the app toolchain.
abstract interface class AgentBinaryArchiveInstaller {
  Future<String> install({
    required Uri archiveUri,
    required String sha256,
    required String destDir,
    required String executableName,
    List<String> extraExecutables = const [],
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  });
}
