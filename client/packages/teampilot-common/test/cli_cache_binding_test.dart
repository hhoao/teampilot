import 'package:test/test.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  group('CliCacheBinding', () {
    test('const constructor carries cacheRel, toolRel and isFile', () {
      const binding = CliCacheBinding(
        cacheRel: 'plugins/cache',
        toolRel: 'home/.cursor/plugins/cache',
        isFile: true,
      );

      expect(binding.cacheRel, 'plugins/cache');
      expect(binding.toolRel, 'home/.cursor/plugins/cache');
      expect(binding.isFile, isTrue);
    });

    test('isFile defaults to false', () {
      const binding = CliCacheBinding(
        cacheRel: 'node_modules',
        toolRel: 'node_modules',
      );

      expect(binding.isFile, isFalse);
    });

    test('isFile can be set explicitly to true', () {
      const binding = CliCacheBinding(
        cacheRel: 'package.json',
        toolRel: 'package.json',
        isFile: true,
      );

      expect(binding.isFile, isTrue);
    });
  });
}
