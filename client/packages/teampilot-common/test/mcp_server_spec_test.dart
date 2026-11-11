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

  test('hashCode is order-insensitive for env maps and consistent with ==', () {
    const a = StdioMcpServer(
      name: 'n',
      command: 'c',
      env: {'A': '1', 'B': '2'},
    );
    const b = StdioMcpServer(
      name: 'n',
      command: 'c',
      env: {'B': '2', 'A': '1'},
    );
    expect(a, b, reason: 'env maps compare key-by-key, order-insensitive');
    expect(a.hashCode, b.hashCode,
        reason: '==-equal instances must share a hashCode');

    const different = StdioMcpServer(
      name: 'n',
      command: 'c',
      env: {'A': '1', 'B': '3'},
    );
    expect(a == different, isFalse);
    expect(a.hashCode == different.hashCode, isFalse,
        reason: 'different map content must produce a different hash');
  });

  test('RemoteMcpServer hashCode is order-insensitive for headers', () {
    const a = RemoteMcpServer(
      name: 'r',
      url: 'https://u',
      headers: {'X': '1', 'Y': '2'},
    );
    const b = RemoteMcpServer(
      name: 'r',
      url: 'https://u',
      headers: {'Y': '2', 'X': '1'},
    );
    expect(a, b);
    expect(a.hashCode, b.hashCode);
  });
}
