import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('StdioMcpServer catalog json round-trips', () {
    const spec = StdioMcpServer(
      name: 'fs',
      command: 'npx',
      args: ['-y', 'server'],
      env: {'TOKEN': 'x'},
      cwd: '/work',
    );
    final json = spec.toCatalogJson();
    expect(json['type'], 'stdio');
    expect(json['command'], 'npx');
    expect(json['args'], ['-y', 'server']);
    final restored = McpServerSpec.fromCatalogJson('fs', json);
    expect(restored, spec);
  });

  test('RemoteMcpServer catalog json round-trips', () {
    const spec = RemoteMcpServer(
      name: 'remote',
      url: 'https://example.com/mcp',
      headers: {'Authorization': 'Bearer x'},
    );
    final json = spec.toCatalogJson();
    expect(json['type'], 'http');
    final restored = McpServerSpec.fromCatalogJson('remote', json);
    expect(restored, spec);
  });

  test('list/map payload equality is order-and-content sensitive', () {
    const a = StdioMcpServer(name: 'n', command: 'c', args: ['x', 'y']);
    const b = StdioMcpServer(name: 'n', command: 'c', args: ['x', 'y']);
    const differentArgs = StdioMcpServer(name: 'n', command: 'c', args: ['y', 'x']);
    expect(a, b);
    expect(a == differentArgs, isFalse,
        reason: 'listEquals is order-sensitive, same as the original model');
  });

  test('fromCatalogJson rejects empty name and missing command/url', () {
    expect(McpServerSpec.fromCatalogJson('  ', {'command': 'c'}), isNull);
    expect(McpServerSpec.fromCatalogJson('n', {}), isNull);
    expect(McpServerSpec.fromCatalogJson('n', {'url': ''}), isNull);
  });
}
