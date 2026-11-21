import 'dart:io';

import 'package:path/path.dart' as p;

/// Product data directory name under the user's share dir.
const teampilotAppDataDirName = 'com.hhoa.teampilot';

/// Normalizes npm/global shims and other extensionless paths for PTY spawn.
String resolveCliSpawnExecutable(String executable) {
  if (!Platform.isWindows) return executable;
  if (!_looksLikePath(executable)) return executable;

  final ext = p.extension(executable).toLowerCase();
  if (const {'.exe', '.cmd', '.bat', '.com'}.contains(ext)) return executable;

  final cmdPath = '$executable.cmd';
  if (File(cmdPath).existsSync()) return cmdPath;
  final exePath = '$executable.exe';
  if (File(exePath).existsSync()) return exePath;
  return executable;
}

bool _looksLikePath(String executable) =>
    executable.contains('/') ||
    executable.contains(r'\') ||
    executable.contains(':');
