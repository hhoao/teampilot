import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/mcp/mcp_import_service.dart';
import '../../support/in_memory_filesystem.dart';

void main() {
  late Directory home;
  late McpImportService importService;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('mcp_import_test_');
    importService = McpImportService(
      fs: LocalFilesystem(),
      homeDirectory: home.path,
      storage: fakeHomeStorage(),
      sources: const [
        McpImportSource(fileName: '.claude.json', sourceId: 'claude-user'),
        McpImportSource(
          fileName: '.flashskyai.json',
          sourceId: 'flashskyai-user',
        ),
      ],
    );
  });

  tearDown(() async {
    if (await home.exists()) await home.delete(recursive: true);
  });

  test('reads every declared MCP import source', () async {
    await File(p.join(home.path, '.flashskyai.json')).writeAsString(
      jsonEncode({
        'mcpServers': {
          'search': {'type': 'stdio', 'command': 'search'},
        },
      }),
    );

    final preview = await importService.previewAgainst(const []);
    expect(preview.newServers.single.importedFrom, 'flashskyai-user');
  });

  test('reads mcpServers from ~/.claude.json', () async {
    await File(p.join(home.path, '.claude.json')).writeAsString(
      jsonEncode({
        'mcpServers': {
          'fetch': {'type': 'stdio', 'command': 'npx'},
        },
      }),
    );

    final preview = await importService.previewAgainst(const []);
    expect(preview.newServers, hasLength(1));
    expect(preview.newServers.first.name, 'fetch');
    expect(preview.newServers.first.importedFrom, 'claude-user');
  });
}
