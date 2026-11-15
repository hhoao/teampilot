import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Spec 10 keeps two copies of Claude's terminal behavior and native commands:
/// the app-side legacy capability and the `teampilot-agent-claude` package
/// copy. Both carry a "Keep in sync" comment, but nothing enforced it — a
/// change to one side would silently diverge runtime behavior between the
/// legacy `CliToolRegistry` and the new `AgentRegistry`.
///
/// This static gate compares their code bodies (imports, exports, comments and
/// blank lines stripped), so any drift in a getter value or command entry
/// fails the build. See also `register_all_content_test.dart` in the bundle
/// package for the same source-assertion pattern.
String _codeBody(String path) {
  final file = File(path);
  expect(
    file.existsSync(),
    isTrue,
    reason: 'missing $path (cwd=${Directory.current.path})',
  );
  return file
      .readAsStringSync()
      .split('\n')
      .map((line) => line.trim())
      .where(
        (line) =>
            line.isNotEmpty &&
            !line.startsWith('import ') &&
            !line.startsWith('export ') &&
            !line.startsWith('//'),
      )
      .join('\n');
}

void main() {
  const copies = [
    (
      app: 'lib/services/cli/claude/capabilities/terminal_behavior.dart',
      package:
          'packages/teampilot-agents/teampilot-agent-claude/lib/src/terminal_behavior.dart',
    ),
    (
      app: 'lib/services/cli/claude/capabilities/native_commands.dart',
      package:
          'packages/teampilot-agents/teampilot-agent-claude/lib/src/native_commands.dart',
    ),
  ];

  for (final copy in copies) {
    test('${copy.app} stays in sync with its agent-package copy', () {
      expect(
        _codeBody(copy.app),
        _codeBody(copy.package),
        reason: 'Update both copies together until Spec 10 converges them.',
      );
    });
  }
}
