import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:teampilot_agents_builder/builder.dart';
import 'package:test/test.dart';

const _bundlePackage = 'teampilot_agents_bundle';
const _fixturePackage = 'teampilot_agent_fixture';
late TestReaderWriter _readerWriter;

const _legacyDefinitions = '''
@TeampilotAgent(id: 'zulu', displayName: 'Zulu', icon: 'zulu.svg')
final class ZuluLegacyDefinition implements AgentDefinition {
  const ZuluLegacyDefinition(Object? context);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

@TeampilotAgent(id: 'alpha', displayName: 'Alpha', icon: 'alpha.svg')
final class AlphaLegacyDefinition implements AgentDefinition {
  const AlphaLegacyDefinition(Object? context);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
''';

const _descriptors = '''
@TeampilotAgentDescriptor(
  id: 'zulu',
  displayName: 'Zulu',
  icon: 'zulu.svg',
)
final class ZuluDescriptor implements kernel.AgentDescriptor {
  ZuluDescriptor();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

@TeampilotAgentDescriptor(
  id: 'alpha',
  displayName: 'Alpha',
  icon: 'alpha.svg',
)
final class AlphaDescriptor implements kernel.AgentDescriptor {
  AlphaDescriptor();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
''';

void main() {
  setUpAll(() async {
    _readerWriter = TestReaderWriter(rootPackage: _bundlePackage);
    await _readerWriter.testing.loadIsolateSources();
  });

  test(
    'discovers legacy definitions and kernel descriptors independently',
    () async {
      final result = await _build();
      expect(result.succeeded, isTrue, reason: result.errors.join('\n'));

      final legacy = _read(result, 'lib/register_all.g.dart');
      final descriptors = _read(result, 'lib/agent_descriptors.g.dart');

      expect(
        legacy,
        contains('List<api.AgentDefinition> createAgentDefinitions('),
      );
      expect(
        legacy.indexOf('AlphaLegacyDefinition(context)'),
        lessThan(legacy.indexOf('ZuluLegacyDefinition(context)')),
      );
      expect(legacy, contains("common.AgentId('alpha'),"));
      expect(legacy, contains("common.AgentId('zulu'),"));

      expect(
        descriptors,
        contains('List<kernel.AgentDescriptor> createAgentDescriptors() => ['),
      );
      expect(
        descriptors.indexOf('AlphaDescriptor(),'),
        lessThan(descriptors.indexOf('ZuluDescriptor(),')),
      );
      expect(descriptors, contains("common.AgentId('alpha'),"));
      expect(descriptors, contains("common.AgentId('zulu'),"));
      expect(descriptors, contains('kernel.AgentRegistry.fromDescriptors('));
      expect(
        descriptors,
        contains(
          'runtime.AgentRuntime createBuiltInAgentRuntime('
          'kernel.AgentBuildContext context, {',
        ),
      );
      expect(descriptors, contains('environment: context.environment,'));
      expect(descriptors, contains('context: context,'));
      expect(
        descriptors,
        contains('defaultId: builtInDescriptorDefaultAgentId,'),
      );
      expect(
        descriptors,
        contains(
          "const common.AgentId builtInDescriptorDefaultAgentId = "
          "common.AgentId('alpha');",
        ),
      );
    },
  );

  test('generated descriptors and imports are deterministic', () async {
    final first = await _build();
    final sources = _sources();
    final second = await _build(
      Map<String, String>.fromEntries(sources.entries.toList().reversed),
    );

    expect(first.succeeded, isTrue, reason: first.errors.join('\n'));
    expect(second.succeeded, isTrue, reason: second.errors.join('\n'));
    expect(
      _read(first, 'lib/agent_descriptors.g.dart'),
      _read(second, 'lib/agent_descriptors.g.dart'),
    );
    expect(
      _read(first, 'lib/register_all.g.dart'),
      _read(second, 'lib/register_all.g.dart'),
    );
  });

  test('generated imports use only manifest-imported agent barrels', () async {
    final result = await _build();
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));

    for (final path in [
      'lib/register_all.g.dart',
      'lib/agent_descriptors.g.dart',
    ]) {
      final generated = _read(result, path);
      final imports = RegExp(r"import '([^']+)'").allMatches(generated);
      expect(imports, isNotEmpty);
      for (final import in imports) {
        final uri = import.group(1)!;
        expect(uri, isNot(contains('package:teampilot/')));
        if (uri.startsWith('package:teampilot_agent_')) {
          expect(
            uri,
            anyOf(
              'package:teampilot_agent_api/teampilot_agent_api.dart',
              'package:teampilot_agent_kernel/teampilot_agent_kernel.dart',
              'package:teampilot_agent_contracts/teampilot_agent_contracts.dart',
              'package:teampilot_agent_runtime/teampilot_agent_runtime.dart',
              'package:$_fixturePackage/teampilot_agent_fixture.dart',
            ),
          );
        }
      }
      expect(generated, isNot(contains('/src/agents.dart')));
    }
  });

  test('rejects duplicate descriptor ids', () async {
    final result = await _build(
      _sources(
        descriptors: _descriptors.replaceFirst("id: 'zulu'", "id: 'alpha'"),
      ),
    );

    expect(result.succeeded, isFalse);
    expect(
      result.errors.join('\n'),
      contains('duplicate descriptor AgentId "alpha"'),
    );
  });

  test('keeps rejecting duplicate legacy ids', () async {
    final result = await _build(
      _sources(
        legacy: _legacyDefinitions.replaceFirst("id: 'zulu'", "id: 'alpha'"),
      ),
    );

    expect(result.succeeded, isFalse);
    expect(result.errors.join('\n'), contains('duplicate AgentId "alpha"'));
  });

  test(
    'requires the default id in both legacy and descriptor catalogs',
    () async {
      final result = await _build(
        _sources(
          descriptors: _descriptors.replaceFirst("id: 'alpha'", "id: 'beta'"),
        ),
      );

      expect(result.succeeded, isFalse);
      expect(
        result.errors.join('\n'),
        contains('has no registered agent descriptor'),
      );
    },
  );

  test(
    'rejects descriptor classes that do not implement AgentDescriptor',
    () async {
      final result = await _build(
        _sources(
          descriptors: _descriptors.replaceFirst(
            'implements kernel.AgentDescriptor',
            '',
          ),
        ),
      );

      expect(result.succeeded, isFalse);
      expect(
        result.errors.join('\n'),
        contains('must implement AgentDescriptor'),
      );
    },
  );

  test('rejects descriptors hidden by the manifest barrel', () async {
    final result = await _build(
      _sources(
        barrel:
            "export 'src/agents.dart' hide AlphaDescriptor, ZuluDescriptor;",
      ),
    );

    expect(result.succeeded, isFalse);
    expect(result.errors.join('\n'), contains('is not exported by any barrel'));
  });

  test('rejects invalid descriptor metadata', () async {
    final result = await _build(
      _sources(
        descriptors: _descriptors.replaceFirst(
          "id: 'zulu'",
          "id: 'Invalid ID'",
        ),
      ),
    );

    expect(result.succeeded, isFalse);
    expect(result.errors.join('\n'), contains('invalid AgentId "Invalid ID"'));
  });
}

Future<TestBuilderResult> _build([Map<String, String>? sources]) => testBuilder(
  agentAggregator(BuilderOptions({})),
  sources ?? _sources(),
  rootPackage: _bundlePackage,
  readerWriter: _readerWriter,
  flattenOutput: true,
);

String _read(TestBuilderResult result, String path) =>
    result.readerWriter.testing.readString(AssetId(_bundlePackage, path));

Map<String, String> _sources({
  String defaultId = 'alpha',
  String legacy = _legacyDefinitions,
  String descriptors = _descriptors,
  String barrel = "export 'src/agents.dart';",
}) => {
  '$_bundlePackage|lib/agent_manifest.dart':
      '''
@AgentManifest(defaultId: '$defaultId')
library;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:$_fixturePackage/teampilot_agent_fixture.dart';
''',
  '$_fixturePackage|lib/teampilot_agent_fixture.dart': barrel,
  '$_fixturePackage|lib/src/agents.dart':
      '''
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show TeampilotAgent, AgentDefinition;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show TeampilotAgentDescriptor;

$legacy
$descriptors
''',
};
