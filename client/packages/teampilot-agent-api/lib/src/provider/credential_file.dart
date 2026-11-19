/// One locally-generated credential file destined for `providers/{tool}/` on the
/// work machine. [relativePath] is relative to that tool dir; [content] may embed
/// absolute paths (e.g. a key file location) that must be rebased to the remote.
class CredentialFile {
  const CredentialFile({required this.relativePath, required this.content});
  final String relativePath;
  final String content;
}
