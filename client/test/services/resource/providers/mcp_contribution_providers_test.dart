import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/mcp_server.dart';
import 'package:teampilot/models/plugin.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/resource/assemblers/mcp_assembler.dart';
import 'package:teampilot/services/resource/contribution/resource_assembly_error.dart';
import 'package:teampilot/services/resource/providers/catalog_mcp_contribution_provider.dart';
import 'package:teampilot/services/resource/providers/extra_mcp_contribution_provider.dart';
import 'package:teampilot/services/resource/providers/mcp_contribution_provider.dart';
import 'package:teampilot/services/resource/providers/plugin_mcp_contribution_provider.dart';
import 'package:teampilot/services/resource/providers/smithery_mcp_contribution_provider.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('MCP provider context snapshots extra entry maps', () {
    final entries = <String, Map<String, Object?>>{
      'extra': {'type': 'stdio', 'command': 'before'},
    };
    final context = McpProviderContext(
      cli: const AgentId('claude'),
      extraServerEntries: entries,
    );

    entries['extra']!['command'] = 'after';
    entries['later'] = {'type': 'stdio', 'command': 'later'};

    expect(context.extraServerEntries.keys, ['extra']);
    expect(context.extraServerEntries['extra']!['command'], 'before');
    expect(
      () => context.extraServerEntries['extra']!['command'] = 'mutated',
      throwsUnsupportedError,
    );
    expect(
      () => context.extraServerEntries['new'] = const {},
      throwsUnsupportedError,
    );
  });

  test('extra contribution origin identifies its entry source', () async {
    final contributions = await ExtraMcpContributionProvider().provide(
      McpProviderContext(
        cli: const AgentId('claude'),
        extraServerEntries: const {
          'team-bus': {'type': 'stdio', 'command': 'bus'},
        },
      ),
    );

    expect(contributions.single.origin.sourceId, 'team-bus');
  });

  test(
    'globally disabled catalog MCP is skipped without a launch diagnostic',
    () async {
      final provider = CatalogMcpContributionProvider(
        catalogLoader: () => [
          McpServer(
            id: 'vscode-mcp',
            name: 'vscode-mcp',
            enabled: false,
            server: const {'type': 'stdio', 'command': 'npx'},
            createdAt: 1,
            updatedAt: 1,
          ),
          McpServer(
            id: 'fetch',
            name: 'fetch',
            server: const {'type': 'stdio', 'command': 'npx'},
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      );

      final result = await const McpAssembler().assemble(
        context: McpProviderContext(
          cli: const AgentId('claude'),
          mcpServerIds: const ['vscode-mcp', 'fetch'],
        ),
        providers: [provider],
      );

      expect(result.servers.map((server) => server.name), ['fetch']);
      expect(result.diagnostics, isEmpty);
    },
  );

  test('unknown catalog MCP ids are reported as warnings', () async {
    final provider = CatalogMcpContributionProvider(
      catalogLoader: () => const <McpServer>[],
    );

    final result = await const McpAssembler().assemble(
      context: McpProviderContext(
        cli: const AgentId('claude'),
        mcpServerIds: const ['vscode-mcp'],
      ),
      providers: [provider],
    );

    expect(result.servers, isEmpty);
    expect(result.diagnostics, hasLength(1));
    expect(
      result.diagnostics.single.message,
      'Unknown MCP catalog id vscode-mcp was discarded.',
    );
  });

  test('catalog provider does not load repository for empty ids', () async {
    var loads = 0;
    final provider = CatalogMcpContributionProvider(
      catalogLoader: () {
        loads++;
        return const [];
      },
    );

    final result = await provider.provide(
      McpProviderContext(cli: const AgentId('claude')),
    );

    expect(result, isEmpty);
    expect(loads, 0);
  });

  test('catalog loader failure keeps the selected source id', () async {
    final provider = CatalogMcpContributionProvider(
      catalogLoader: () => throw StateError('catalog unavailable'),
    );

    expect(
      () => const McpAssembler().assemble(
        context: McpProviderContext(
          cli: const AgentId('claude'),
          mcpServerIds: ['catalog-a'],
        ),
        providers: [provider],
      ),
      throwsA(
        isA<ResourceAssemblyException>().having(
          (error) => error.diagnostics.single,
          'diagnostic',
          isA<ResourceAssemblyError>()
              .having((error) => error.providerId, 'provider', 'catalog')
              .having((error) => error.sourceId, 'source', 'catalog-a'),
        ),
      ),
    );
  });

  test('plugin manifest failure keeps the plugin id', () async {
    final root = await Directory.systemTemp.createTemp('mcp_plugin_provider_');
    addTearDown(() => root.delete(recursive: true));
    final pluginDir = Directory('${root.path}/plugin-a');
    await pluginDir.create(recursive: true);
    await File('${pluginDir.path}/.mcp.json').writeAsString('{invalid');

    final plugin = Plugin(
      id: 'plugin-a',
      name: 'Plugin A',
      description: '',
      version: '1.0.0',
      directory: 'plugin-a',
      capabilities: const PluginCapabilities(),
      installedAt: 0,
      updatedAt: 0,
    );
    final provider = PluginMcpContributionProvider(
      fs: LocalFilesystem(),
      pluginsRoot: root.path,
      catalog: [plugin],
      enabledPluginIds: const ['plugin-a'],
    );

    expect(
      () => const McpAssembler().assemble(
        context: McpProviderContext(cli: const AgentId('claude')),
        providers: [provider],
      ),
      throwsA(
        isA<ResourceAssemblyException>().having(
          (error) => error.diagnostics.single,
          'diagnostic',
          isA<ResourceAssemblyError>()
              .having((error) => error.providerId, 'provider', 'plugin')
              .having((error) => error.sourceId, 'source', 'plugin-a'),
        ),
      ),
    );
  });

  test('Smithery wrapper preserves lower provider error metadata', () {
    final provider = SmitheryMcpContributionProvider(
      source: _FailingProvider(),
    );

    expect(
      () => const McpAssembler().assemble(
        context: McpProviderContext(cli: const AgentId('claude')),
        providers: [provider],
      ),
      throwsA(
        isA<ResourceAssemblyException>().having(
          (error) => error.diagnostics.single,
          'diagnostic',
          isA<ResourceAssemblyError>()
              .having((error) => error.providerId, 'provider', 'catalog')
              .having((error) => error.sourceId, 'source', 'catalog-a'),
        ),
      ),
    );
  });

  test('Smithery wrapper keeps the concrete underlying source id', () {
    final provider = SmitheryMcpContributionProvider(
      source: _OrdinaryFailingProvider(),
    );

    expect(
      () => const McpAssembler().assemble(
        context: McpProviderContext(
          cli: const AgentId('claude'),
          sourceId: 'wrong-wrapper-context',
        ),
        providers: [provider],
      ),
      throwsA(
        isA<ResourceAssemblyException>().having(
          (error) => error.diagnostics.single,
          'diagnostic',
          isA<ResourceAssemblyError>()
              .having((error) => error.providerId, 'provider', 'catalog')
              .having((error) => error.sourceId, 'source', 'catalog-a'),
        ),
      ),
    );
  });
}

final class _FailingProvider implements McpContributionProvider {
  @override
  String get providerId => 'catalog';

  @override
  Future<Iterable<McpContribution>> provide(McpProviderContext context) {
    throw ResourceAssemblyException([
      ResourceAssemblyError.provider(
        resourceKind: ResourceContributionKind.mcp,
        cli: context.cli,
        providerId: providerId,
        sourceId: 'catalog-a',
        message: 'catalog failed',
      ),
    ]);
  }
}

final class _OrdinaryFailingProvider
    implements McpContributionProvider, McpContributionProviderSourceMetadata {
  @override
  String get providerId => 'catalog';

  @override
  String get activeSourceId => 'catalog-a';

  @override
  Future<Iterable<McpContribution>> provide(McpProviderContext context) {
    throw StateError('catalog failed');
  }
}
