import 'dart:async';

import 'package:analyzer/dart/element/element.dart';
import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';
import 'package:teampilot_common/teampilot_common.dart';

Builder agentAggregator(BuilderOptions options) => _AgentAggregator();

const _agentChecker = TypeChecker.fromUrl(
  'package:teampilot_agent_api/teampilot_agent_api.dart#TeampilotAgent',
);
const _manifestChecker = TypeChecker.fromUrl(
  'package:teampilot_agent_api/teampilot_agent_api.dart#AgentManifest',
);
const _definitionChecker = TypeChecker.fromUrl(
  'package:teampilot_agent_api/teampilot_agent_api.dart#AgentDefinition',
);

final class _AgentAggregator extends Builder {
  @override
  Map<String, List<String>> get buildExtensions => const {
    'lib/agent_manifest.dart': ['lib/register_all.g.dart'],
  };

  @override
  Future<void> build(BuildStep step) async {
    final manifestLibrary =
        await step.resolver.libraryFor(step.inputId);
    final manifestAnnotation =
        _manifestChecker.firstAnnotationOf(manifestLibrary);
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

    final found = <_Found>[];
    final seenIds = <String>{};
    await for (final library in step.resolver.libraries) {
      final importUri = _packageUri(library);
      if (importUri == null) continue;
      for (final annotated
          in LibraryReader(library).annotatedWith(_agentChecker)) {
        final element = annotated.element;
        if (element is! ClassElement) {
          throw StateError(
            '$importUri: @TeampilotAgent must annotate a class, '
            'got ${element.name}',
          );
        }
        if (!_definitionChecker.isAssignableFrom(element)) {
          throw StateError(
            '$importUri: ${element.name} must implement AgentDefinition',
          );
        }
        final annotation = annotated.annotation;
        final id = annotation.read('id').stringValue;
        final displayName = annotation.read('displayName').stringValue;
        final icon = annotation.read('icon').stringValue;
        if (!AgentId(id).isValid) {
          throw StateError('$importUri: invalid AgentId "$id"');
        }
        if (!seenIds.add(id)) {
          throw StateError('$importUri: duplicate AgentId "$id"');
        }
        if (displayName.isEmpty || icon.isEmpty) {
          throw StateError(
            '$importUri: @TeampilotAgent($id) needs displayName and icon',
          );
        }
        found.add(_Found(
          id: id,
          className: element.name!,
          importUri: importUri,
        ));
      }
    }

    if (!seenIds.contains(defaultId)) {
      throw StateError(
        '@AgentManifest(defaultId: "$defaultId") has no registered agent',
      );
    }
    found.sort((a, b) => a.id.compareTo(b.id));

    final buffer = StringBuffer('// GENERATED CODE - DO NOT MODIFY BY HAND\n')
      ..writeln("import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;")
      ..writeln("import 'package:teampilot_common/teampilot_common.dart' as common;");
    for (var i = 0; i < found.length; i++) {
      buffer.writeln("import '${found[i].importUri}' as a$i;");
    }
    buffer
      ..writeln(
        '\nvoid registerAllAgents(api.AgentRegistry registry, '
        'api.AgentContext context) {',
      )
      ..writeln("  registry.defaultId = const common.AgentId('$defaultId');");
    for (var i = 0; i < found.length; i++) {
      buffer.writeln('  registry.register(a$i.${found[i].className}(context));');
    }
    buffer.writeln('}');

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
