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
const _descriptorAnnotationChecker = TypeChecker.fromUrl(
  'package:teampilot_agent_kernel/src/agent_descriptor_annotation.dart#'
  'TeampilotAgentDescriptor',
);
const _descriptorChecker = TypeChecker.fromUrl(
  'package:teampilot_agent_kernel/src/agent_descriptor.dart#AgentDescriptor',
);

final class _AgentAggregator extends Builder {
  @override
  Map<String, List<String>> get buildExtensions => const {
    'lib/agent_manifest.dart': [
      'lib/register_all.g.dart',
      'lib/agent_descriptors.g.dart',
    ],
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
    final defaultId = ConstantReader(
      manifestAnnotation,
    ).read('defaultId').stringValue;
    if (!AgentId(defaultId).isValid) {
      throw StateError('${step.inputId}: invalid defaultId "$defaultId"');
    }

    final barrelsByPackage = _manifestBarrels(manifestLibrary);
    final found = await _discover(step, barrelsByPackage);
    if (!found.definitionIds.contains(defaultId)) {
      throw StateError(
        '@AgentManifest(defaultId: "$defaultId") has no registered agent',
      );
    }
    if (!found.descriptorIds.contains(defaultId)) {
      throw StateError(
        '@AgentManifest(defaultId: "$defaultId") has no registered agent '
        'descriptor',
      );
    }

    found.definitions.sort((a, b) => a.id.compareTo(b.id));
    found.descriptors.sort((a, b) => a.id.compareTo(b.id));
    await step.writeAsString(
      AssetId(step.inputId.package, 'lib/register_all.g.dart'),
      _legacySource(defaultId, found.definitions),
    );
    await step.writeAsString(
      AssetId(step.inputId.package, 'lib/agent_descriptors.g.dart'),
      _descriptorSource(defaultId, found.descriptors),
    );
  }
}

Map<String, List<_Barrel>> _manifestBarrels(LibraryElement manifestLibrary) {
  final barrelsByPackage = <String, List<_Barrel>>{};
  for (final import in manifestLibrary.firstFragment.libraryImports) {
    final directiveUri = import.uri;
    if (directiveUri is! DirectiveUriWithRelativeUriString) continue;
    final uriString = directiveUri.relativeUriString;
    final uri = Uri.tryParse(uriString);
    if (uri == null || uri.scheme != 'package' || uri.pathSegments.length < 2) {
      continue;
    }
    final package = uri.pathSegments.first;
    if (!_isAgentPackage(package)) continue;
    final library = import.importedLibrary;
    if (library == null) {
      throw StateError(
        'agent_manifest.dart: unable to resolve agent barrel "$uriString"',
      );
    }
    final barrels = barrelsByPackage.putIfAbsent(package, () => []);
    if (barrels.every((barrel) => barrel.uri != uriString)) {
      barrels.add(_Barrel(uri: uriString, library: library));
    }
  }
  return barrelsByPackage;
}

Future<_Discovered> _discover(
  BuildStep step,
  Map<String, List<_Barrel>> barrelsByPackage,
) async {
  final definitions = <_Found>[];
  final descriptors = <_Found>[];
  final definitionIds = <String>{};
  final descriptorIds = <String>{};

  await for (final library in step.resolver.libraries) {
    final declaringUri = _packageUri(library);
    if (declaringUri == null) continue;
    final declaringPackage = Uri.parse(declaringUri).pathSegments.first;
    if (!_isAgentPackage(declaringPackage)) continue;
    final barrels = barrelsByPackage[declaringPackage] ?? const <_Barrel>[];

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
      final agent = _readAgent(
        annotated: annotated,
        element: element,
        declaringUri: declaringUri,
        barrels: barrels,
        annotationName: 'TeampilotAgent',
      );
      if (!definitionIds.add(agent.id)) {
        throw StateError('$declaringUri: duplicate AgentId "${agent.id}"');
      }
      definitions.add(agent);
    }

    for (final annotated in LibraryReader(
      library,
    ).annotatedWith(_descriptorAnnotationChecker)) {
      final element = annotated.element;
      if (element is! ClassElement) {
        throw StateError(
          '$declaringUri: @TeampilotAgentDescriptor must annotate a class, '
          'got ${element.name}',
        );
      }
      if (!_descriptorChecker.isAssignableFrom(element)) {
        throw StateError(
          '$declaringUri: ${element.name} must implement AgentDescriptor',
        );
      }
      final descriptor = _readAgent(
        annotated: annotated,
        element: element,
        declaringUri: declaringUri,
        barrels: barrels,
        annotationName: 'TeampilotAgentDescriptor',
      );
      if (!descriptorIds.add(descriptor.id)) {
        throw StateError(
          '$declaringUri: duplicate descriptor AgentId "${descriptor.id}"',
        );
      }
      descriptors.add(descriptor);
    }
  }

  return _Discovered(
    definitions: definitions,
    descriptors: descriptors,
    definitionIds: definitionIds,
    descriptorIds: descriptorIds,
  );
}

_Found _readAgent({
  required AnnotatedElement annotated,
  required ClassElement element,
  required String declaringUri,
  required List<_Barrel> barrels,
  required String annotationName,
}) {
  final annotation = annotated.annotation;
  final id = annotation.read('id').stringValue;
  final displayName = annotation.read('displayName').stringValue;
  final icon = annotation.read('icon').stringValue;
  if (!AgentId(id).isValid) {
    throw StateError('$declaringUri: invalid AgentId "$id"');
  }
  if (displayName.trim().isEmpty || icon.trim().isEmpty) {
    throw StateError(
      '$declaringUri: @$annotationName($id) needs displayName and icon',
    );
  }
  final className = element.name!;
  final exportingBarrels =
      barrels
          .where(
            (barrel) =>
                LibraryReader(barrel.library).findType(className) == element,
          )
          .toList()
        ..sort((a, b) => a.uri.compareTo(b.uri));
  if (exportingBarrels.isEmpty) {
    final importedBarrels = barrels.map((barrel) => barrel.uri).join(', ');
    throw StateError(
      '$declaringUri: @$annotationName($id) is not exported by any barrel '
      'imported in agent_manifest.dart'
      '${importedBarrels.isEmpty ? '' : ' ($importedBarrels)'}. '
      'Add an exporting package barrel to agent_manifest.dart.',
    );
  }
  return _Found(
    id: id,
    className: className,
    importUri: exportingBarrels.first.uri,
  );
}

String _legacySource(String defaultId, List<_Found> found) {
  final aliases = _aliases(found);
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
  _writeImports(buffer, aliases);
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
  for (final agent in found) {
    buffer.writeln(
      '  ${aliases[agent.importUri]}.${agent.className}(context),',
    );
  }
  buffer
    ..writeln('];')
    ..writeln()
    ..writeln('/// Every agent identity emitted by [createAgentDefinitions],')
    ..writeln('/// in id order. Usable before the registry is configured.')
    ..writeln('const List<common.AgentId> builtInAgentIds = <common.AgentId>[');
  for (final agent in found) {
    buffer.writeln("  common.AgentId('${agent.id}'),");
  }
  buffer
    ..writeln('];')
    ..writeln('// dart format on');
  return buffer.toString();
}

String _descriptorSource(String defaultId, List<_Found> found) {
  final aliases = _aliases(found);
  final buffer =
      StringBuffer(
          '// GENERATED CODE - DO NOT MODIFY BY HAND\n'
          '// dart format off\n',
        )
        ..writeln(
          "import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' "
          'as kernel;',
        )
        ..writeln(
          "import 'package:teampilot_common/teampilot_common.dart' as common;",
        )
        ..writeln(
          "import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart' "
          'as contracts;',
        )
        ..writeln(
          "import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart' "
          'as runtime;',
        );
  _writeImports(buffer, aliases);
  buffer
    ..writeln()
    ..writeln(
      'const common.AgentId builtInDescriptorDefaultAgentId = '
      "common.AgentId('$defaultId');",
    )
    ..writeln()
    ..writeln('/// Kernel descriptors in deterministic id order.')
    ..writeln('List<kernel.AgentDescriptor> createAgentDescriptors() => [');
  for (final descriptor in found) {
    buffer.writeln(
      '  ${aliases[descriptor.importUri]}.${descriptor.className}(),',
    );
  }
  buffer
    ..writeln('];')
    ..writeln()
    ..writeln(
      '/// Every identity emitted by [createAgentDescriptors], in id order.',
    )
    ..writeln(
      'const List<common.AgentId> builtInDescriptorAgentIds = '
      '<common.AgentId>[',
    );
  for (final descriptor in found) {
    buffer.writeln("  common.AgentId('${descriptor.id}'),");
  }
  buffer
    ..writeln('];')
    ..writeln()
    ..writeln(
      '/// Builds the immutable built-in registry for one host context.',
    )
    ..writeln(
      'kernel.AgentRegistry createAgentRegistry('
      'kernel.AgentBuildContext context) =>',
    )
    ..writeln('    kernel.AgentRegistry.fromDescriptors(')
    ..writeln('      createAgentDescriptors(),')
    ..writeln('      context: context,')
    ..writeln('      defaultId: builtInDescriptorDefaultAgentId,')
    ..writeln('    );')
    ..writeln()
    ..writeln(
      '/// Creates one revision-scoped runtime over the built-in registry.',
    )
    ..writeln(
      'runtime.AgentRuntime createBuiltInAgentRuntime('
      'kernel.AgentBuildContext context, {',
    )
    ..writeln('  kernel.AgentRegistry? registry,')
    ..writeln('  required contracts.SeatConnector connector,')
    ..writeln('  required contracts.SeatRecoveryHandler recovery,')
    ..writeln('  required contracts.AgentRuntimeLogger logger,')
    ..writeln('  required contracts.RuntimeEventJournal journal,')
    ..writeln('  required contracts.EventPublisher publisher,')
    ..writeln('  required DateTime Function() clock,')
    ..writeln('  required String Function() idGenerator,')
    ..writeln('  List<runtime.RuntimeProjection> projections = const [],')
    ..writeln('  contracts.HistoryReader? historyReader,')
    ..writeln('}) => runtime.AgentRuntime(')
    ..writeln('  registry: registry ?? createAgentRegistry(context),')
    ..writeln('  services: context.services,')
    ..writeln('  environment: context.environment,')
    ..writeln('  connector: connector,')
    ..writeln('  recovery: recovery,')
    ..writeln('  logger: logger,')
    ..writeln('  journal: journal,')
    ..writeln('  publisher: publisher,')
    ..writeln('  clock: clock,')
    ..writeln('  idGenerator: idGenerator,')
    ..writeln('  projections: projections,')
    ..writeln('  historyReader: historyReader,')
    ..writeln(');')
    ..writeln('// dart format on');
  return buffer.toString();
}

Map<String, String> _aliases(List<_Found> found) {
  final importUris = found.map((agent) => agent.importUri).toSet().toList()
    ..sort();
  return <String, String>{
    for (var i = 0; i < importUris.length; i++) importUris[i]: 'a$i',
  };
}

void _writeImports(StringBuffer buffer, Map<String, String> aliases) {
  for (final entry in aliases.entries) {
    buffer.writeln("import '${entry.key}' as ${entry.value};");
  }
}

bool _isAgentPackage(String package) =>
    package.startsWith('teampilot_agent_') &&
    package != 'teampilot_agent_api' &&
    package != 'teampilot_agent_kernel';

String? _packageUri(LibraryElement library) {
  final uri = Uri.parse(library.identifier);
  if (uri.scheme == 'package') return library.identifier;
  if (uri.scheme == 'asset' && uri.pathSegments.length > 2) {
    return 'package:${uri.pathSegments.first}/'
        '${uri.pathSegments.skip(2).join('/')}';
  }
  return null;
}

final class _Barrel {
  const _Barrel({required this.uri, required this.library});

  final String uri;
  final LibraryElement library;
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

final class _Discovered {
  const _Discovered({
    required this.definitions,
    required this.descriptors,
    required this.definitionIds,
    required this.descriptorIds,
  });

  final List<_Found> definitions;
  final List<_Found> descriptors;
  final Set<String> definitionIds;
  final Set<String> descriptorIds;
}
