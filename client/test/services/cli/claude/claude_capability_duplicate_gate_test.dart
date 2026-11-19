import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app used to keep a second copy of Claude's terminal behavior and native
/// commands next to the `teampilot-agent-claude` package copy, guarded by a
/// "keep in sync" gate (Spec 10).
///
/// The implementation now lives in the package only; the app files are
/// re-exports. This gate fails if an implementation grows back on the app side,
/// which would re-introduce the drift the old gate guarded against.
void main() {
  const appFiles = [
    'lib/services/cli/claude/capabilities/terminal_behavior.dart',
    'lib/services/cli/claude/capabilities/native_commands.dart',
  ];

  for (final path in appFiles) {
    test('$path is a re-export of the agent package', () {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: 'missing $path');

      final code = file
          .readAsStringSync()
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty && !line.startsWith('//'))
          .toList();

      expect(code, isNotEmpty);
      expect(
        code.every((line) => line.startsWith('export ') || line.startsWith("'") || line.contains("'package:") || line.startsWith('show') || line.endsWith(';')),
        isTrue,
        reason:
            '$path should only re-export the package implementation '
            '(found: $code)',
      );
    });
  }
}
