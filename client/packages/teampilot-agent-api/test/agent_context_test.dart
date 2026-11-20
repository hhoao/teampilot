import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class _NoopStorage implements AgentStorage {
  @override
  String homeDirectory() => '/tmp';
  @override
  Map<String, Object?>? readJson(String path) => null;
  @override
  void writeJson(String path, Map<String, Object?> value) {}
}

final class _NoopFileSystem implements AgentFileSystem {
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async => const _NoopStat();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];

  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> atomicWrite(String path, String content) async {}

  @override
  Future<void> removeRecursive(String path) async {}
}

final class _NoopStat implements AgentFileStat {
  const _NoopStat();
  @override
  bool get exists => false;
  @override
  bool get isFile => false;
  @override
  bool get isSymlink => false;
  @override
  bool get isDirectory => false;
  @override
  int? get size => null;
  @override
  DateTime? get mtime => null;
}

final class _NoopProcessRunner implements AgentProcessRunner {
  @override
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) => (exitCode: 0, stdout: '', stderr: '');
}

final class _NoopModelCatalog implements AgentModelCatalog {
  @override
  List<Map<String, Object?>> providers(AgentId id) => const [];
}

final class _NoopAcpRuntime implements AgentAcpRuntime {
  @override
  String? locateAdapter(AgentId id) => null;
}

final class _NoopHookRuntime implements AgentHookRuntime {
  @override
  String renderGlueScript(String hookId, String event, String command) => '';
}

final class _NoopLocalization implements AgentLocalization {
  @override
  String label(String key) => key;
}

final class _NoopLogger implements AgentLogger {
  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

AgentPorts fullPorts() => AgentPorts(
  storage: _NoopStorage(),
  fileSystem: _NoopFileSystem(),
  processRunner: _NoopProcessRunner(),
  modelCatalog: _NoopModelCatalog(),
  acpRuntime: _NoopAcpRuntime(),
  hookRuntime: _NoopHookRuntime(),
  localization: _NoopLocalization(),
  logger: _NoopLogger(),
);

void main() {
  test('missing() reports every absent port', () {
    expect(
      const AgentPorts().missing(),
      containsAll(<String>[
        'storage',
        'fileSystem',
        'processRunner',
        'modelCatalog',
        'acpRuntime',
        'hookRuntime',
        'localization',
        'logger',
      ]),
    );
  });

  test('missing() is empty for a complete set', () {
    expect(fullPorts().missing(), isEmpty);
  });

  test('AgentContext exposes the ports', () {
    final ports = fullPorts();
    expect(AgentContext(ports: ports).ports, same(ports));
  });

  test('AgentContext fails fast listing missing ports', () {
    expect(
      () => AgentContext(ports: const AgentPorts()),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Missing agent ports: storage'),
        ),
      ),
    );
  });
}
