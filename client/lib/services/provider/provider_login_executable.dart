import '../remote/remote_cli_readiness.dart';
import '../storage/runtime_context.dart';

/// Resolves the executable an interactive provider login should run.
///
/// The login child runs on the home plane, so a local-only check is wrong for
/// SSH/Termux homes. Missing on the home plane returns null (caller toasts);
/// probe failures keep [fallback] so the login dialog can still try.
Future<String?> resolveProviderLoginExecutable({
  required StorageBackendMode mode,
  required String fallback,
  required String? Function() resolveLocal,
  required Future<RemoteCliReadiness> Function()? probeRemote,
}) async {
  switch (mode) {
    case StorageBackendMode.native:
      return resolveLocal();
    case StorageBackendMode.wsl:
      return fallback;
    case StorageBackendMode.ssh:
      final probe = probeRemote;
      if (probe == null) return fallback;
      try {
        final result = await probe();
        return switch (result) {
          RemoteCliMissing() => null,
          RemoteCliReady(:final path) => path,
          _ => fallback,
        };
      } on Object {
        return fallback;
      }
  }
}
