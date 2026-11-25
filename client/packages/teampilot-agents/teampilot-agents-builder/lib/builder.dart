import 'dart:async';

import 'package:analyzer/dart/element/element.dart';
import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';
import 'package:teampilot_common/teampilot_common.dart';

Builder agentAggregator(BuilderOptions options) => _AgentAggregator();

const _agentChecker = TypeChecker.fromUrl(
  'package:teampilot_agent_api/src/annotation.dart#TeampilotAgent',
);
const _manifestChecker = TypeChecker.fromUrl(
  'package:teampilot_agent_api/src/annotation.dart#AgentManifest',
);
const _definitionChecker = TypeChecker.fromUrl(
  'package:teampilot_agent_api/src/agent_definition.dart#AgentDefinition',
);

final class _AgentAggregator extends Builder {
  @override
  Map<String, List<String>> get buildExtensions => const {
    'lib/agent_manifest.dart': ['lib/register_all.g.dart'],
  };

  @override
  Future<void> build(BuildStep step) async {
    final manifestLibrary = await step.resolver.libraryFor(step.inputId);
    final manifestAnnotation = _manifestChecker.firstAnnotationOf(
      manifestLibrary,
    );
    if (manifestAnnotation == null) {
      throw StateError(
        '${step.inputId}: missing @AgentManifest on the library directive',
      );
    }
    final manifestValues = ConstantReader(manifestAnnotation);
    final defaultId = manifestValues.read('defaultId').stringValue;
    if (!AgentId(defaultId).isValid) {
      throw StateError('${step.inputId}: invalid defaultId "$defaultId"');
    }

    final manifestSource = await step.readAsString(step.inputId);
    final barrelByPackage = <String, String>{};
    for (final match in RegExp(
      r"import\s+'package:([a-z0-9_]+)/([^']+)'",
    ).allMatches(manifestSource)) {
      final package = match.group(1)!;
      if (!package.startsWith('teampilot_agent_') ||
          package == 'teampilot_agent_api') {
        continue;
      }
      barrelByPackage[package] = 'package:$package/${match.group(2)}';
    }

    final found = <_Found>[];
    final seenIds = <String>{};
    await for (final library in step.resolver.libraries) {
      final declaringUri = _packageUri(library);
      if (declaringUri == null) continue;
      final declaringPackage = Uri.parse(declaringUri).pathSegments.first;
      for (final annotated in LibraryReader(
        library,
      ).annotatedWith(_agentChecker)) {
        final element = annotated.element;
        if (element is! ClassElement) {
          throw StateError(
            '$declaringUri: @TeampilotAgent must annotate a class, '
            'got ${element.name}',
          );
        }
        if (!_definitionChecker.isAssignableFrom(element)) {
          throw StateError(
            '$declaringUri: ${element.name} must implement AgentDefinition',
          );
        }
        final annotation = annotated.annotation;
        final id = annotation.read('id').stringValue;
        final displayName = annotation.read('displayName').stringValue;
        final icon = annotation.read('icon').stringValue;
        if (!AgentId(id).isValid) {
          throw StateError('$declaringUri: invalid AgentId "$id"');
        }
        if (!seenIds.add(id)) {
          throw StateError('$declaringUri: duplicate AgentId "$id"');
        }
        if (displayName.isEmpty || icon.isEmpty) {
          throw StateError(
            '$declaringUri: @TeampilotAgent($id) needs displayName and icon',
          );
        }
        final barrel = barrelByPackage[declaringPackage];
        if (barrel == null) {
          throw StateError(
            '$declaringUri: @TeampilotAgent($id) is not exported by any '
            'barrel imported in ${step.inputId}. Add its package barrel '
            'to agent_manifest.dart.',
          );
        }
        found.add(_Found(id: id, className: element.name!, importUri: barrel));
      }
    }

    if (!seenIds.contains(defaultId)) {
      throw StateError(
        '@AgentManifest(defaultId: "$defaultId") has no registered agent',
      );
    }
    found.sort((a, b) => a.id.compareTo(b.id));
    final importUris = found.map((f) => f.importUri).toSet().toList()..sort();
    final aliasByUri = <String, String>{
      for (var i = 0; i < importUris.length; i++) importUris[i]: 'a$i',
    };

    final buffer =
        StringBuffer(
            '// GENERATED CODE - DO NOT MODIFY BY HAND\n'
            '// dart format off\n',
          )
          ..writeln(
            "import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;",
          )
          ..writeln(
            "import 'package:teampilot_common/teampilot_common.dart' as common;",
          );
    for (final uri in importUris) {
      buffer.writeln("import '$uri' as ${aliasByUri[uri]};");
    }
    buffer
      ..writeln()
      ..writeln(
        "const common.AgentId builtInDefaultAgentId = "
        "common.AgentId('$defaultId');",
      )
      ..writeln()
      ..writeln(
        'List<api.AgentDefinition> createAgentDefinitions('
        'api.AgentContext context) => [',
      );
    for (final f in found) {
      buffer.writeln(
        '  ${aliasByUri[f.importUri]}.${f.className}(context),',
      );
    }
    buffer
      ..writeln('];')
      ..writeln()
      ..writeln('/// Every agent identity emitted by [createAgentDefinitions],')
      ..writeln('/// in id order. Usable before the registry is configured.')
      ..writeln(
        'const List<common.AgentId> builtInAgentIds = <common.AgentId>[',
      );
    for (final f in found) {
      buffer.writeln("  common.AgentId('${f.id}'),");
    }
    buffer
      ..writeln('];')
      ..writeln('// dart format on');

    await step.writeAsString(
      AssetId(step.inputId.package, 'lib/register_all.g.dart'),
      buffer.toString(),
    );
  }
}

String? _packageUri(LibraryElement library) {
  final uri = Uri.parse(library.identifier);
  if (uri.scheme == 'package') return library.identifier;
  if (uri.scheme == 'asset' && uri.pathSegments.length > 2) {
    return 'package:${uri.pathSegments.first}/'
        '${uri.pathSegments.skip(2).join('/')}';
  }
  return null;
}

final class _Found {
  const _Found({
    required this.id,
    required this.className,
    required this.importUri,
  });

  final String id;
  final String className;
  final String importUri;
}
