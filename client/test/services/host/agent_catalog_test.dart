import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'whenConfigured stays pending until the catalog is configured',
    () async {
      final catalog = AgentCatalog();
      var completed = false;
      unawaited(catalog.whenConfigured.then((_) => completed = true));

      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);

      catalog.configureForTestWithNoopPorts();
      await catalog.whenConfigured;
      expect(completed, isTrue);
    },
  );

  test('whenConfigured resolves immediately once configured', () async {
    final catalog = AgentCatalog()..configureForTestWithNoopPorts();
    await catalog.whenConfigured;
    expect(catalog.whenConfigured, completes);
  });

  test('resetForTest makes whenConfigured pending again', () async {
    final catalog = AgentCatalog()..configureForTestWithNoopPorts();
    await catalog.whenConfigured;

    catalog.resetForTest();
    var completed = false;
    unawaited(catalog.whenConfigured.then((_) => completed = true));
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
  });
}
