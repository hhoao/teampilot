import 'dart:convert';
import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

class ClaudeProviderCredentialsService {
  ClaudeProviderCredentialsService({
    required AgentHomeStorage storage,
    required AgentWritableFileSystem fs,
    required String basePath,
    this.claudeExecutable = 'claude',
    String? Function()? resolveClaudeExecutable,
    String? Function()? resolveHomeDirectory,
    AgentCredentialHost? hostRunner,
  }) : _storage = storage,
       _fs = fs,
       _basePath = basePath.trim(),
       _resolveClaudeExecutable = resolveClaudeExecutable,
       _resolveHomeDirectory = resolveHomeDirectory,
       _hostRunner = hostRunner;

  static const credentialsFileName = '.credentials.json';

  static bool _isSymlink(AgentFileStat stat) =>
      stat is AgentSymlinkStat && stat.isSymlink;

  final AgentHomeStorage _storage;
  final AgentWritableFileSystem _fs;
  final String _basePath;
  final String claudeExecutable;
  final String? Function()? _resolveClaudeExecutable;
  final String? Function()? _resolveHomeDirectory;
  final AgentCredentialHost? _hostRunner;

  String providerDir(String providerId) =>
      _fs.pathContext.join(_basePath, 'providers', 'claude', providerId.trim());

  String credentialPath(String providerId) =>
      _fs.pathContext.join(providerDir(providerId), credentialsFileName);

  String globalCredentialPath(String homeDirectory) => _fs.pathContext.join(
    homeDirectory.trim(),
    '.claude',
    '.credentials.json',
  );

  String globalClaudeConfigDir(String homeDirectory) =>
      _fs.pathContext.join(homeDirectory.trim(), '.claude');

  String _resolvedHome([String? homeDirectory]) {
    final explicit = homeDirectory?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    return _resolveHomeDirectory?.call()?.trim() ?? '';
  }

  String effectiveCredentialPath(
    String providerId, {
    CredentialBindingKind binding = CredentialBindingKind.linked,
    String? homeDirectory,
  }) {
    final home = _resolvedHome(homeDirectory);
    if (binding == CredentialBindingKind.linked && home.isNotEmpty) {
      return globalCredentialPath(home);
    }
    return credentialPath(providerId);
  }

  /// OAuth access token from the effective credential file, or null when the
  /// binding has no usable token (missing, empty, or expired).
  ///
  /// The Claude account can list its models through `GET /v1/models` with this
  /// bearer token; the API-key path cannot see subscription-only models.
  Future<String?> readAccessToken(
    String providerId, {
    CredentialBindingKind binding = CredentialBindingKind.linked,
    String? homeDirectory,
  }) async {
    final path = effectiveCredentialPath(
      providerId,
      binding: binding,
      homeDirectory: homeDirectory,
    );
    final raw = await _fs.readString(path);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final oauth = decoded['claudeAiOauth'];
      if (oauth is! Map) return null;
      final token = oauth['accessToken']?.toString().trim() ?? '';
      if (token.isEmpty) return null;
      final expiresAt = (oauth['expiresAt'] as num?)?.toInt() ?? 0;
      if (expiresAt > 0) {
        final millis = expiresAt > 1000000000000 ? expiresAt : expiresAt * 1000;
        if (DateTime.now().millisecondsSinceEpoch >= millis - 60 * 1000) {
          return null;
        }
      }
      return token;
    } on FormatException {
      return null;
    }
  }

  Future<CredentialProbe> probe(
    String providerId, {
    CredentialBindingKind binding = CredentialBindingKind.linked,
    String? homeDirectory,
  }) async {
    final path = effectiveCredentialPath(
      providerId,
      binding: binding,
      homeDirectory: homeDirectory,
    );
    final stat = await _fs.stat(path);
    final ready =
        await _credentialExistsAt(path) && await _credentialHasUsableAuth(path);
    return CredentialProbe(
      providerId: providerId,
      status: ready ? CredentialStatus.ready : CredentialStatus.missing,
      credentialPath: path,
      updatedAt: stat.mtime,
    );
  }

  Future<CredentialActionResult> importFromGlobal(
    String providerId, {
    required String homeDirectory,
    bool replace = false,
    CredentialBindingKind binding = CredentialBindingKind.linked,
  }) async {
    if (binding == CredentialBindingKind.linked) {
      return materializeLinkedBinding(
        providerId,
        homeDirectory: homeDirectory,
        replace: replace,
      );
    }
    final src = globalCredentialPath(homeDirectory);
    return _importCopy(providerId, src, replace: replace);
  }

  Future<CredentialActionResult> importFromFile(
    String providerId,
    String sourcePath, {
    bool replace = false,
  }) async {
    return _importCopy(
      providerId,
      sourcePath,
      replace: replace,
      binding: CredentialBindingKind.isolated,
    );
  }

  Future<CredentialActionResult> materializeLinkedBinding(
    String providerId, {
    required String homeDirectory,
    bool replace = true,
  }) async {
    final global = globalCredentialPath(homeDirectory);
    if (!(await _credentialExistsAt(global))) {
      return CredentialActionResult.failure(
        CredentialActionFailure(
          code: CredentialActionFailureCode.sourceMissing,
          path: global,
        ),
      );
    }
    await _fs.ensureDir(providerDir(providerId));
    final dest = credentialPath(providerId);

    // Check whether dest is already a symlink.  Use readSymlinkTarget rather
    // than stat().isSymlink because dart:io FileStat.stat follows symlinks and
    // reports `file` for a valid symlink-to-file, which would bypass this
    // early-return and cause a remove+recreate cycle.  When multiple members
    // launch concurrently, that cycle produces a PathExistsException race.
    final existingTarget = await _fs.readSymlinkTarget(dest);
    if (existingTarget != null) {
      return CredentialActionResult.success;
    }

    final destStat = await _fs.stat(dest);
    if (destStat.exists && !replace) {
      return CredentialActionResult.failure(
        const CredentialActionFailure(
          code: CredentialActionFailureCode.destinationExists,
        ),
      );
    }
    if (destStat.exists) {
      await _fs.removeRecursive(dest);
    }
    if (await _fs.createSymlink(target: global, linkPath: dest)) {
      return CredentialActionResult.success;
    }
    // Out-of-plane `~/.claude` cannot be projected as a symlink onto the
    // work plane (SSH / ManifestFilesystem). Copy bytes instead.
    return _importCopy(providerId, global, replace: replace);
  }

  Future<CredentialActionResult> _importCopy(
    String providerId,
    String src, {
    required bool replace,
    CredentialBindingKind binding = CredentialBindingKind.isolated,
  }) async {
    final srcStat = await _fs.stat(src);
    if (!srcStat.isFile) {
      return CredentialActionResult.failure(
        CredentialActionFailure(
          code: CredentialActionFailureCode.sourceMissing,
          path: src,
        ),
      );
    }
    final dest = credentialPath(providerId);
    final destStat = await _fs.stat(dest);
    if (!replace && await _credentialExistsAt(dest)) {
      return CredentialActionResult.failure(
        const CredentialActionFailure(
          code: CredentialActionFailureCode.destinationExists,
        ),
      );
    }
    if (destStat.exists) {
      await _fs.removeRecursive(dest);
    }
    await _fs.ensureDir(providerDir(providerId));
    final bytes = await _fs.readBytes(src);
    if (bytes == null) {
      return CredentialActionResult.failure(
        CredentialActionFailure(
          code: CredentialActionFailureCode.sourceUnreadable,
          path: src,
        ),
      );
    }
    if (!_validateCredentialBytes(bytes)) {
      return CredentialActionResult.failure(
        const CredentialActionFailure(
          code: CredentialActionFailureCode.invalidCredential,
        ),
      );
    }
    await _fs.writeBytes(dest, bytes);
    if (!(await probe(providerId, binding: binding)).isReady) {
      return CredentialActionResult.failure(
        const CredentialActionFailure(
          code: CredentialActionFailureCode.verifyFailed,
        ),
      );
    }
    return CredentialActionResult.success;
  }

  bool _validateCredentialBytes(List<int> bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      return decoded is Map && decoded.isNotEmpty;
    } on Object {
      return false;
    }
  }

  Future<CredentialLinkResult> ensureLinked(
    String sessionClaudeDir,
    String providerId, {
    CredentialBindingKind binding = CredentialBindingKind.linked,
    String? homeDirectory,
  }) async {
    final home = _resolvedHome(homeDirectory);
    if (binding == CredentialBindingKind.linked && home.isNotEmpty) {
      final materialize = await materializeLinkedBinding(
        providerId,
        homeDirectory: home,
        replace: true,
      );
      if (!materialize.ok &&
          !(await _credentialExistsAt(globalCredentialPath(home)))) {
        return CredentialLinkResult.missing;
      }
    }

    final sessionPath = _fs.pathContext.join(
      sessionClaudeDir,
      credentialsFileName,
    );
    final src = effectiveCredentialPath(
      providerId,
      binding: binding,
      homeDirectory: home,
    );
    if (!(await _credentialExistsAt(src))) {
      return CredentialLinkResult.missing;
    }
    if (!await _credentialHasUsableAuth(src)) {
      // File/symlink exists but OAuth tokens are empty/expired stubs — Claude
      // still shows the login screen. Treat as missing so launch warns.
      return CredentialLinkResult.missing;
    }

    final sessionStat = await _fs.stat(sessionPath);
    if (sessionStat.isFile || _isSymlink(sessionStat)) {
      if (!await _sessionCredentialNeedsRelink(sessionPath, src)) {
        return CredentialLinkResult.alreadyPresent;
      }
      await _fs.removeRecursive(sessionPath);
    }

    await _fs.ensureDir(sessionClaudeDir);
    if (await _fs.createSymlink(target: src, linkPath: sessionPath)) {
      return CredentialLinkResult.linked;
    }
    final bytes = await _fs.readBytes(src);
    if (bytes == null) return CredentialLinkResult.missing;
    await _fs.writeBytes(sessionPath, bytes);
    return CredentialLinkResult.copied;
  }

  Future<bool> _credentialExistsAt(String path) async {
    final stat = await _fs.stat(path);
    if (stat.isFile) return true;
    if (!_isSymlink(stat)) return false;
    final target = await _fs.readSymlinkTarget(path);
    if (target == null || target.trim().isEmpty) return false;
    return (await _fs.stat(target)).isFile;
  }

  /// True when [.credentials.json] has a non-empty OAuth access or refresh token.
  ///
  /// Claude Code writes a stub file after logout / failed refresh
  /// (`accessToken: ""`, `expiresAt: 0`). Linking that stub still leaves the
  /// TUI on the login screen — existence alone is not "ready".
  Future<bool> _credentialHasUsableAuth(String path) async {
    final resolved = await _resolveCredentialFilePath(path);
    if (resolved == null) return false;
    final bytes = await _fs.readBytes(resolved);
    if (bytes == null || bytes.isEmpty) return false;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) return false;
      final oauth = decoded['claudeAiOauth'];
      if (oauth is! Map) return false;
      final access = '${oauth['accessToken'] ?? ''}'.trim();
      final refresh = '${oauth['refreshToken'] ?? ''}'.trim();
      return access.isNotEmpty || refresh.isNotEmpty;
    } on FormatException {
      return false;
    }
  }

  Future<String?> _resolveCredentialFilePath(String path) async {
    final stat = await _fs.stat(path);
    if (stat.isFile) return path;
    if (!_isSymlink(stat)) return null;
    final target = await _fs.readSymlinkTarget(path);
    if (target == null || target.trim().isEmpty) return null;
    return (await _fs.stat(target)).isFile ? target : null;
  }

  Future<bool> _sessionCredentialNeedsRelink(
    String sessionPath,
    String srcPath,
  ) async {
    final sessionStat = await _fs.stat(sessionPath);
    if (!sessionStat.isFile && !_isSymlink(sessionStat)) return true;
    if (_isSymlink(sessionStat)) {
      final target = await _fs.readSymlinkTarget(sessionPath);
      return target != srcPath;
    }
    final srcStat = await _fs.stat(srcPath);
    if (!srcStat.isFile && !_isSymlink(srcStat)) return true;
    final sessionMtime = sessionStat.mtime;
    final srcMtime = srcStat.mtime;
    if (sessionMtime == null || srcMtime == null) return false;
    return srcMtime.isAfter(sessionMtime);
  }

  Map<String, String> loginEnvironment(
    String providerId, {
    required PathDialect dialect,
    CredentialBindingKind binding = CredentialBindingKind.linked,
    String? homeDirectory,
  }) {
    final home = _resolvedHome(homeDirectory);
    var configDir = binding == CredentialBindingKind.linked && home.isNotEmpty
        ? globalClaudeConfigDir(home)
        : providerDir(providerId);
    if (_fs.addressing == PathAddressing.windows) {
      // The config dir is a host-plane value; the login child may run under a
      // different dialect (WSL `/mnt/c`, Git Bash `/c`).
      configDir = spellPathForProcess(
        configDir,
        addressing: PathAddressing.windows,
        dialect: dialect,
      );
    }
    return {'CLAUDE_CONFIG_DIR': configDir, 'CCGUI_CLI_LOGIN_AUTHORIZED': '1'};
  }

  String _resolvedClaudeExecutable() {
    final resolved = _resolveClaudeExecutable?.call()?.trim();
    if (resolved != null && resolved.isNotEmpty) return resolved;
    return claudeExecutable;
  }

  AgentCredentialHost get _host =>
      _hostRunner ??
      (throw StateError(
        'ClaudeProviderCredentialsService requires an AgentCredentialHost '
        '(home: ${_storage.home})',
      ));

  Future<HostRunResult> _runClaude(
    List<String> subcommand, {
    required String providerId,
    required bool login,
    Map<String, String> platformEnv = const {},
    CredentialBindingKind binding = CredentialBindingKind.linked,
    String? homeDirectory,
  }) async {
    final preferencePath = _resolvedClaudeExecutable();
    final host = _host;
    final request = host.buildRequest(
      preferencePath: preferencePath,
      arguments: subcommand,
      environment: {
        ...platformEnv,
        ...loginEnvironment(
          providerId,
          dialect: host.cliPathDialect(preferencePath),
          binding: binding,
          homeDirectory: homeDirectory,
        ),
      },
    );
    return login ? host.runLogin(request) : host.run(request);
  }

  Future<CredentialActionResult> runAuthLogin(
    String providerId, {
    Map<String, String> platformEnv = const {},
    CredentialBindingKind binding = CredentialBindingKind.linked,
    String? homeDirectory,
  }) async {
    await _fs.ensureDir(providerDir(providerId));
    final executable = _resolvedClaudeExecutable();
    try {
      final result = await _runClaude(
        const ['auth', 'login'],
        providerId: providerId,
        platformEnv: platformEnv,
        binding: binding,
        homeDirectory: homeDirectory,
        login: true,
      );
      if (binding == CredentialBindingKind.linked) {
        final home = _resolvedHome(homeDirectory);
        if (home.isNotEmpty) {
          await materializeLinkedBinding(
            providerId,
            homeDirectory: home,
            replace: true,
          );
        }
      }
      return await loginCommandResult(
        hostResult: result,
        ready: (await probe(
          providerId,
          binding: binding,
          homeDirectory: homeDirectory,
        )).isReady,
        executable: executable,
      );
    } on ProcessException {
      return loginProcessError(executable);
    }
  }

  Future<CredentialActionResult> revokeCredentials(
    String providerId, {
    Map<String, String> platformEnv = const {},
    CredentialBindingKind binding = CredentialBindingKind.linked,
    String? homeDirectory,
  }) async {
    if (!(await probe(
      providerId,
      binding: binding,
      homeDirectory: homeDirectory,
    )).isReady) {
      return CredentialActionResult.failure(
        const CredentialActionFailure(
          code: CredentialActionFailureCode.revokeFailed,
        ),
      );
    }
    final executable = _resolvedClaudeExecutable();
    try {
      final result = await _runClaude(
        const ['auth', 'logout'],
        providerId: providerId,
        platformEnv: platformEnv,
        binding: binding,
        homeDirectory: homeDirectory,
        login: false,
      );
      if (result.exitCode != 0) {
        return CredentialActionResult.failure(
          CredentialActionFailure(
            code: CredentialActionFailureCode.revokeFailed,
            exitCode: result.exitCode,
          ),
        );
      }
    } on ProcessException {
      return loginProcessError(executable);
    }
    if (binding == CredentialBindingKind.linked) {
      final linkPath = credentialPath(providerId);
      if (_isSymlink(await _fs.stat(linkPath))) {
        await _fs.removeRecursive(linkPath);
      }
    } else {
      final path = credentialPath(providerId);
      if ((await _fs.stat(path)).exists) {
        await _fs.removeRecursive(path);
      }
    }
    return revokeVerifyResult(
      !(await probe(
        providerId,
        binding: binding,
        homeDirectory: homeDirectory,
      )).isReady,
    );
  }
}
