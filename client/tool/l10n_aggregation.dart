import 'dart:convert';
import 'dart:io';

const agentI18nSourceDirectory = 'assets/i18n';
const slangInputRelativePath = '.dart_tool/slang/input';
const _translationFilePattern = '.i18n.json';
final _translationFileName = RegExp(
  r'^([A-Za-z_][A-Za-z0-9_]*)_(en|zh)\.i18n\.json$',
);

final class I18nAggregationResult {
  const I18nAggregationResult({
    required this.outputDirectory,
    required this.agentFileCount,
    required this.agentNamespaces,
  });

  final Directory outputDirectory;
  final int agentFileCount;
  final List<String> agentNamespaces;
}

Future<I18nAggregationResult> aggregateI18n({
  required Directory clientRoot,
  Directory? outputDirectory,
}) async {
  final sharedDirectory = Directory('${clientRoot.path}/lib/i18n');
  if (!sharedDirectory.existsSync()) {
    throw StateError('Missing shared i18n directory: ${sharedDirectory.path}');
  }
  final agentsDirectory = Directory(
    '${clientRoot.path}/packages/teampilot-agents',
  );
  if (!agentsDirectory.existsSync()) {
    throw StateError(
      'Missing agent packages directory: ${agentsDirectory.path}',
    );
  }

  final sources = <_I18nSource>[];
  final outputNames = <String, _I18nSource>{};
  final sharedLocales = <String, Map<String, Map<String, dynamic>>>{};
  final agentLocales = <String, Map<String, Map<String, dynamic>>>{};
  var agentFileCount = 0;

  for (final file in sharedDirectory.listSync().whereType<File>()) {
    final source = _readSource(file, owner: 'app');
    if (!source.isTranslationFile) continue;
    _addSource(source, sources, outputNames);
    sharedLocales.putIfAbsent(source.namespace!, () => {})[source.locale!] =
        source.values!;
  }
  for (final entry in sharedLocales.entries) {
    _requireBothLocales(entry.value.keys, owner: 'Namespace "${entry.key}"');
    _validateTranslationParity(entry.value, owner: 'Namespace "${entry.key}"');
  }

  final packageDirectories =
      agentsDirectory
          .listSync()
          .whereType<Directory>()
          .where(
            (directory) => directory.path
                .split(Platform.pathSeparator)
                .last
                .startsWith('teampilot-agent-'),
          )
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final package in packageDirectories) {
    final directory = Directory('${package.path}/$agentI18nSourceDirectory');
    if (!directory.existsSync()) continue;
    for (final file in directory.listSync().whereType<File>()) {
      final source = _readSource(file, owner: package.path);
      if (!source.isTranslationFile) continue;
      _addSource(source, sources, outputNames);
      agentLocales.putIfAbsent(source.namespace!, () => {})[source.locale!] =
          source.values!;
      agentFileCount++;
    }
  }
  for (final entry in agentLocales.entries) {
    _requireBothLocales(
      entry.value.keys,
      owner: 'Agent namespace "${entry.key}"',
    );
    _validateTranslationParity(
      entry.value,
      owner: 'Agent namespace "${entry.key}"',
    );
  }

  final output =
      outputDirectory ??
      Directory('${clientRoot.path}/$slangInputRelativePath');
  if (output.existsSync()) output.deleteSync(recursive: true);
  output.createSync(recursive: true);
  sources.sort((a, b) => a.file.path.compareTo(b.file.path));
  for (final source in sources) {
    final name = source.file.path.split(Platform.pathSeparator).last;
    source.file.copySync('${output.path}/$name');
  }

  final namespaces = agentLocales.keys.toList()..sort();
  return I18nAggregationResult(
    outputDirectory: output,
    agentFileCount: agentFileCount,
    agentNamespaces: namespaces,
  );
}

void _requireBothLocales(Iterable<String> locales, {required String owner}) {
  final names = locales.toSet();
  if (names.length == 2 && names.contains('en') && names.contains('zh')) return;
  throw StateError(
    '$owner must provide both en and zh; found ${names.join(', ')}',
  );
}

final _placeholderPattern = RegExp(
  r'\{([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([^{}]+)\}',
);
final _pluralKeyPattern = RegExp(r'^(.*)\(param=([A-Za-z_][A-Za-z0-9_]*)\)$');

void _validateTranslationParity(
  Map<String, Map<String, dynamic>> locales, {
  required String owner,
}) {
  final en = _translationShape(locales['en']!);
  final zh = _translationShape(locales['zh']!);
  final enKeys = en.keys.toSet();
  final zhKeys = zh.keys.toSet();
  if (enKeys.length != zhKeys.length || !enKeys.every(zhKeys.contains)) {
    final missing = enKeys.difference(zhKeys).toList()..sort();
    final extra = zhKeys.difference(enKeys).toList()..sort();
    throw StateError(
      '$owner must have matching en/zh translation keys; '
      'missing in zh: $missing, extra in zh: $extra',
    );
  }
  for (final key in enKeys) {
    final enPlaceholders = en[key]!;
    final zhPlaceholders = zh[key]!;
    if (enPlaceholders.length != zhPlaceholders.length ||
        !enPlaceholders.every(zhPlaceholders.contains)) {
      throw StateError('$owner has mismatched placeholders for "$key"');
    }
  }
}

Map<String, Set<String>> _translationShape(Map<String, dynamic> values) =>
    _collectTranslationShape(values, prefix: '');

Map<String, Set<String>> _collectTranslationShape(
  Map<String, dynamic> values, {
  required String prefix,
}) {
  final shape = <String, Set<String>>{};
  for (final entry in values.entries) {
    final value = entry.value;
    final plural = _pluralKeyPattern.firstMatch(entry.key);
    if (plural != null && value is Map<String, dynamic>) {
      final base = plural.group(1)!;
      final path = prefix.isEmpty ? base : '$prefix.$base';
      shape[path] = {
        '${plural.group(2)}:int',
        ..._placeholders(jsonEncode(value)),
      };
      continue;
    }
    final path = prefix.isEmpty ? entry.key : '$prefix.${entry.key}';
    if (value is Map<String, dynamic>) {
      shape[path] = const {};
      shape.addAll(_collectTranslationShape(value, prefix: path));
      continue;
    }
    final text = value is String ? value : jsonEncode(value);
    shape[path] = _placeholders(text);
  }
  return shape;
}

Set<String> _placeholders(String text) => _placeholderPattern
    .allMatches(text)
    .map((match) => '${match.group(1)}:${match.group(2)!.trim()}')
    .toSet();

_I18nSource _readSource(File file, {required String owner}) {
  final name = file.path.split(Platform.pathSeparator).last;
  if (!name.endsWith(_translationFilePattern)) {
    return _I18nSource(file: file, owner: owner);
  }
  final match = _translationFileName.firstMatch(name);
  if (match == null) {
    throw StateError('Invalid i18n filename: ${file.path}');
  }
  final decoded = jsonDecode(file.readAsStringSync());
  if (decoded is! Map<String, dynamic>) {
    throw StateError('Translation source must be a JSON object: ${file.path}');
  }
  return _I18nSource(
    file: file,
    owner: owner,
    namespace: match.group(1),
    locale: match.group(2),
    values: decoded,
  );
}

void _addSource(
  _I18nSource source,
  List<_I18nSource> sources,
  Map<String, _I18nSource> outputNames,
) {
  final name = source.file.path.split(Platform.pathSeparator).last;
  final existing = outputNames[name];
  if (existing != null) {
    throw StateError(
      'Duplicate translation namespace "$name" in ${existing.owner} and '
      '${source.owner}',
    );
  }
  outputNames[name] = source;
  sources.add(source);
}

final class _I18nSource {
  const _I18nSource({
    required this.file,
    required this.owner,
    this.namespace,
    this.locale,
    this.values,
  });

  final File file;
  final String owner;
  final String? namespace;
  final String? locale;
  final Map<String, dynamic>? values;

  bool get isTranslationFile => namespace != null;
}
