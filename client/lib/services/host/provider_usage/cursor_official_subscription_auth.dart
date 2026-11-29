import '../../../models/managed_provider.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import '../../io/filesystem.dart';
import '../../provider_usage/cli_credential_source.dart';
import '../../provider_usage/managed_provider_usage_adapter.dart';
import '../../provider_usage/adapters/official_credential_files.dart';

class CursorOfficialSubscriptionAuthReader
    implements OfficialSubscriptionAuthReader {
  CursorOfficialSubscriptionAuthReader({
    required Filesystem fs,
    required String basePath,
    CursorHomeLayout? layout,
  }) : _fs = fs,
       _basePath = basePath,
       _layout = layout ?? CursorHomeLayout(pathContext: fs.pathContext);

  final Filesystem _fs;
  final String _basePath;
  final CursorHomeLayout _layout;

  @override
  Future<ProviderCredentialScope?> read(ManagedProvider provider) async {
    final isolatedHome = _fs.pathContext.join(
      _basePath,
      'providers',
      'cursor',
      provider.id.trim(),
      'home',
    );
    final tokens = await _cursorTokens(
      _layout.authJson(isolatedHome),
      isolatedHome,
    );
    if (tokens != null) {
      return ManagedProviderAccessTokenScope(
        accessToken: tokens.accessToken,
        accountId: tokens.userId,
      );
    }
    missingOfficialCredential();
  }

  Future<({String accessToken, String? userId})?> _cursorTokens(
    String authPath,
    String home,
  ) async {
    final json = await readOfficialCredentialJson(_fs, authPath);
    final access = '${json?['accessToken'] ?? ''}'.trim();
    if (access.isEmpty) return null;
    final fromAuth = '${json?['userId'] ?? ''}'.trim();
    if (fromAuth.isNotEmpty) {
      return (accessToken: access, userId: fromAuth);
    }
    final cliConfig = await readOfficialCredentialJson(
      _fs,
      _layout.cliConfig(home),
    );
    final authInfo = cliConfig?['authInfo'];
    final fromCli = authInfo is Map ? '${authInfo['userId'] ?? ''}'.trim() : '';
    return (accessToken: access, userId: fromCli.isEmpty ? null : fromCli);
  }
}
