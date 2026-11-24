import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../cursor_home_layout.dart';

@immutable
class CursorUsageAuth extends Equatable {
  const CursorUsageAuth({
    required this.token,
    required this.account,
    required this.userId,
    required this.expiresAtMs,
    required this.modifiedAtMs,
    this.providerId,
  });

  final String token;
  final String account;
  final String userId;
  final int expiresAtMs;
  final int modifiedAtMs;

  /// Provider-home directory name the token came from, or null for a global
  /// auth file (`~/.cursor`). Display-only; used to tell multiple provider
  /// homes for the same account apart on the usage page.
  final String? providerId;

  String get cookie => 'WorkosCursorSessionToken=$userId%3A%3A$token';

  @override
  List<Object?> get props => [
    token,
    account,
    userId,
    expiresAtMs,
    modifiedAtMs,
    providerId,
  ];
}

/// Resolves a live Cursor OAuth token from the app's isolated provider homes,
/// then from global Cursor auth files.
///
/// Cursor's dashboard usage is account-level. TeamPilot may have several
/// provider homes; the longest-lived unexpired token wins so an old, expired
/// provider cannot shadow the account currently in use.
final class CursorUsageAuthResolver {
  CursorUsageAuthResolver({
    required AgentWritableFileSystem fs,
    required String basePath,
    required String home,
    CursorHomeLayout? layout,
    DateTime Function()? now,
  }) : _fs = fs,
       _basePath = basePath,
       _home = home,
       _layout = layout ?? CursorHomeLayout(pathContext: fs.pathContext),
       _now = now ?? DateTime.now;

  final AgentWritableFileSystem _fs;
  final String _basePath;
  final String _home;
  final CursorHomeLayout _layout;
  final DateTime Function() _now;

  /// Every token, newest first, one entry per account.
  ///
  /// With [includeExpired] (the account registry uses this) expired tokens are
  /// returned too so the usage page can show "expired, sign in again" instead
  /// of silently dropping the account. The default keeps the old contract for
  /// the session usage page: only unexpired tokens.
  Future<List<CursorUsageAuth>> resolveAll({
    bool includeExpired = false,
  }) async {
    final candidates = await _candidatePaths();
    final byAccount = <String, CursorUsageAuth>{};
    for (final path in candidates) {
      final auth = await _readAuth(
        path,
        includeExpired: includeExpired,
        providerId: _providerIdOf(path),
      );
      if (auth == null) continue;
      final existing = byAccount[auth.account];
      if (existing == null ||
          auth.modifiedAtMs > existing.modifiedAtMs ||
          (auth.modifiedAtMs == existing.modifiedAtMs &&
              auth.expiresAtMs > existing.expiresAtMs)) {
        byAccount[auth.account] = auth;
      }
    }
    final values = byAccount.values.toList()
      ..sort((a, b) => b.modifiedAtMs.compareTo(a.modifiedAtMs));
    return values;
  }

  /// Provider-home directory name embedded in an auth path, or null when the
  /// path is a global auth file (`~/.config/cursor/auth.json`).
  String? _providerIdOf(String path) {
    final match = RegExp(
      r'providers[/\\]cursor[/\\]([^/\\]+)[/\\]home[/\\]',
    ).firstMatch(path);
    return match?.group(1);
  }

  /// The newest unexpired token, kept for the session usage page.
  Future<CursorUsageAuth?> resolve() async {
    final all = await resolveAll();
    return all.isEmpty ? null : all.first;
  }

  Future<List<String>> _candidatePaths() async {
    final path = _fs.pathContext;
    final out = <String>[];
    final seen = <String>{};
    final providersRoot = path.join(_basePath, 'providers', 'cursor');
    if ((await _fs.stat(providersRoot)).isDirectory) {
      final entries = await _fs.listDir(providersRoot);
      entries.sort((a, b) => a.name.compareTo(b.name));
      for (final entry in entries) {
        if (!entry.isDirectory) continue;
        final home = path.join(providersRoot, entry.name, 'home');
        final auth = _layout.authJson(home);
        if (seen.add(auth)) out.add(auth);
      }
    }
    for (final candidate in _layout.globalAuthJsonCandidates(_home)) {
      if (seen.add(candidate)) out.add(candidate);
    }
    return out;
  }

  Future<CursorUsageAuth?> _readAuth(
    String path, {
    required bool includeExpired,
    String? providerId,
  }) async {
    final stat = await _fs.stat(path);
    if (!stat.isFile) return null;
    final raw = await _fs.readString(path);
    if (raw == null || raw.trim().isEmpty) return null;
    Map<String, Object?> json;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      json = Map<String, Object?>.from(decoded);
    } on Object {
      return null;
    }
    final token = json['accessToken']?.toString().trim() ?? '';
    if (token.isEmpty) return null;
    final claims = _claims(token);
    if (claims == null) return null;
    final expiresAtMs = (claims['exp'] as num?)?.toInt() ?? 0;
    final nowMs = _now().millisecondsSinceEpoch;
    if (!includeExpired && expiresAtMs * 1000 <= nowMs + 60000) return null;
    final sub = claims['sub']?.toString().trim() ?? '';
    if (sub.isEmpty) return null;
    final userId = sub.split('|').where((part) => part.isNotEmpty).last;
    if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(userId)) return null;
    return CursorUsageAuth(
      token: token,
      account: sha256.convert(utf8.encode(sub)).toString().substring(0, 16),
      userId: userId,
      expiresAtMs: expiresAtMs * 1000,
      modifiedAtMs: stat.mtime?.millisecondsSinceEpoch ?? 0,
      providerId: providerId,
    );
  }

  Map<String, Object?>? _claims(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final decoded = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      final json = jsonDecode(decoded);
      if (json is! Map) return null;
      return Map<String, Object?>.from(json);
    } on Object {
      return null;
    }
  }
}
