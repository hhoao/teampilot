import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathAddressing, PathDialect;

import 'cli_launch_context.dart';

/// Normalized workspace access inputs shared by CLI-specific encodings.
final class WorkspaceAccess {
  WorkspaceAccess({
    required this.workingDirectory,
    required List<String> additionalDirectories,
  }) : additionalDirectories = List.unmodifiable(additionalDirectories);

  final String? workingDirectory;
  final List<String> additionalDirectories;

  bool get isEmpty => workingDirectory == null && additionalDirectories.isEmpty;

  factory WorkspaceAccess.fromContext(CliLaunchContext context) {
    final workingDirectory = _spellOptionalPath(
      context.workingDirectory,
      context,
    );
    final additionalDirectories = [
      for (final directory in context.additionalDirectories)
        if (_spellOptionalPath(directory, context) case final spelled?) spelled,
    ];

    return WorkspaceAccess(
      workingDirectory: workingDirectory,
      additionalDirectories: additionalDirectories,
    );
  }
}

String? _spellOptionalPath(String? path, CliLaunchContext context) {
  final trimmed = path?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  // Only a Windows-addressed value handed to a Windows-side POSIX wrapper needs
  // translation. A POSIX-addressed value is already the child's spelling, and a
  // native dialect pair is the identity.
  final needsSpelling =
      context.addressing == PathAddressing.windows &&
      (context.dialect == PathDialect.wsl ||
          context.dialect == PathDialect.msys);
  if (!needsSpelling) return trimmed;
  return spellPathForProcess(
    trimmed,
    addressing: PathAddressing.windows,
    dialect: context.dialect,
  );
}
