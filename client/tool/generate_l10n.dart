import 'dart:io';

import 'l10n_aggregation.dart';

Future<int> generateLocalizations({required Directory clientRoot}) async {
  try {
    final result = await aggregateI18n(clientRoot: clientRoot);
    stdout.writeln(
      'Aggregated ${result.agentFileCount} agent translation files '
      '(${result.agentNamespaces.join(', ')}) into '
      '${result.outputDirectory.path}',
    );
    final process = await Process.start(
      Platform.resolvedExecutable,
      ['run', 'slang'],
      workingDirectory: clientRoot.path,
      mode: ProcessStartMode.inheritStdio,
    );
    final code = await process.exitCode;
    if (code == 0) _updateRegenerationHint(clientRoot);
    return code;
  } catch (error) {
    stderr.writeln('Localization generation failed: $error');
    return 1;
  }
}

void _updateRegenerationHint(Directory clientRoot) {
  final generated = File('${clientRoot.path}/lib/l10n/translations.g.dart');
  final source = generated.readAsStringSync();
  final updated = source.replaceFirst(
    '/// To regenerate, run: `dart run slang`',
    '/// To regenerate, run: `dart run tool/generate_l10n.dart`',
  );
  if (updated != source) generated.writeAsStringSync(updated);
}

Future<void> main(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln('Usage: dart run tool/generate_l10n.dart');
    return;
  }
  if (args.isNotEmpty) {
    stderr.writeln('Unknown argument: ${args.single}');
    exitCode = 64;
    return;
  }
  final clientRoot = File.fromUri(Platform.script).parent.parent;
  exitCode = await generateLocalizations(clientRoot: clientRoot);
}
