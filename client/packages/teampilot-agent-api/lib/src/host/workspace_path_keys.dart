import 'dart:io';

import 'package:path/path.dart' as p;

import '../agent_ports.dart';

import '../launch/cli_launch_context.dart';

/// Normalizes a workspace path for stable comparison/storage.
String agentNormalizeWorkspacePath(
  String path, {
  required bool usesPosixPaths,
}) {
  final trimmed = path.trim();
  if (trimmed.isEmpty || trimmed.startsWith('~')) return trimmed;
  final String normalized;
  if (trimmed.startsWith('/') && !trimmed.startsWith('//')) {
    normalized = p.Context(style: p.Style.posix).normalize(trimmed);
  } else {
    normalized = p.normalize(trimmed);
  }
  if (Platform.isWindows && usesPosixPaths) {
    final wsl = windowsPathToWsl(normalized);
    if (wsl != null) {
      return p.Context(style: p.Style.posix).normalize(wsl);
    }
  }
  return normalized;
}

/// Every metadata / trust lookup key for a workspace path.
Iterable<String> agentWorkspaceMetadataKeys(
  String path, {
  required bool usesPosixPaths,
}) {
  final trimmed = path.trim();
  if (trimmed.isEmpty) return const [];

  if (!Platform.isWindows) {
    return [agentNormalizeWorkspacePath(path, usesPosixPaths: usesPosixPaths)];
  }

  return _windowsWorkspaceMetadataKeys(trimmed, path, usesPosixPaths);
}

Set<String> _windowsWorkspaceMetadataKeys(
  String trimmed,
  String original,
  bool usesPosixPaths,
) {
  final keys = <String>{};

  void addWindowsPathKeys(String windowsPath) {
    final norm = p.normalize(windowsPath);
    if (norm.isEmpty) return;
    keys.add(norm);
    final forward = norm.replaceAll(r'\', '/');
    keys.add(forward);
    keys.add(forward.replaceAll('/', r'\'));
    final wsl = windowsPathToWsl(norm);
    if (wsl != null) {
      keys.add(p.Context(style: p.Style.posix).normalize(wsl));
    }
  }

  void addPosixPathKeys(String posixPath) {
    final norm = p.Context(style: p.Style.posix).normalize(posixPath);
    if (norm.isEmpty) return;
    keys.add(norm);
    final windows = agentWslPathToWindows(norm);
    if (windows != null) addWindowsPathKeys(windows);
  }

  if (trimmed.startsWith('/')) {
    addPosixPathKeys(trimmed);
    final normalized = agentNormalizeWorkspacePath(
      original,
      usesPosixPaths: usesPosixPaths,
    );
    if (normalized.isNotEmpty) addPosixPathKeys(normalized);
  } else {
    addWindowsPathKeys(trimmed);
    final normalized = agentNormalizeWorkspacePath(
      original,
      usesPosixPaths: usesPosixPaths,
    );
    if (normalized.isNotEmpty) addWindowsPathKeys(normalized);
  }
  return keys;
}

/// Inverse of [windowsPathToWsl] for `/mnt/<drive>/...` paths.
String? agentWslPathToWindows(String path) {
  final trimmed = path.trim();
  if (!trimmed.startsWith('/')) return null;
  final normalized = p.Context(style: p.Style.posix).normalize(trimmed);
  final match = RegExp(r'^/mnt/([a-zA-Z])(?:/(.*))?$').firstMatch(normalized);
  if (match == null) return null;
  final drive = match.group(1)!.toUpperCase();
  final rest = match.group(2);
  if (rest == null || rest.isEmpty) return '$drive:\\';
  return p.normalize('$drive:\\${rest.replaceAll('/', r'\')}');
}

Future<Set<String>> agentCollectTrustedProjectKeys({
  required AgentFileSystem fs,
  required bool usesPosixPaths,
  required Iterable<String> directories,
}) async {
  final keys = <String>{};
  for (final directory in directories) {
    final trimmed = directory.trim();
    if (trimmed.isEmpty) continue;
    for (final pathKey in agentWorkspaceMetadataKeys(
      trimmed,
      usesPosixPaths: usesPosixPaths,
    )) {
      keys.add(pathKey);
      final gitRoot = await agentFindCanonicalGitRoot(
        fs,
        pathKey,
        usesPosixPaths: usesPosixPaths,
      );
      if (gitRoot != null) {
        keys.addAll(
          agentWorkspaceMetadataKeys(gitRoot, usesPosixPaths: usesPosixPaths),
        );
      }
    }
  }
  return keys;
}

Future<String?> agentFindCanonicalGitRoot(
  AgentFileSystem fs,
  String startPath, {
  required bool usesPosixPaths,
}) async {
  var current = agentNormalizeWorkspacePath(
    startPath,
    usesPosixPaths: usesPosixPaths,
  );
  if (current.isEmpty) return null;

  final ctx = fs.pathContext;
  while (true) {
    final gitPath = ctx.join(current, '.git');
    final stat = await fs.stat(gitPath);
    if (stat.exists) return current;
    final parent = ctx.dirname(current);
    if (parent == current) return null;
    current = parent;
  }
}
