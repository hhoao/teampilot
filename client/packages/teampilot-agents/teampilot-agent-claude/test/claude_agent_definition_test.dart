import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('ClaudeAgentDefinition exposes id, metadata, capability and ui', () {
    final definition = ClaudeAgentDefinition(
      AgentContext(
        ports: AgentPorts(
          storage: _Stub(),
          fileSystem: _Stub(),
          processRunner: _Stub(),
          modelCatalog: _Stub(),
          acpRuntime: _Stub(),
          hookRuntime: _Stub(),
          localization: _Stub(),
          logger: _Stub(),
        ),
      ),
    );

    expect(definition.id, const AgentId('claude'));
    expect(definition.metadata.displayName, 'Claude Code');
    expect(definition.metadata.icon,
        'packages/teampilot_agent_claude/assets/claude.svg');
    expect(definition.metadata.transport, containsAll(<String>['pty', 'acp']));
    expect(definition.capabilities, isNotEmpty);
    expect(
      definition.capabilities.whereType<CliTransportCapability>().single
          .supports(CliTransport.acp),
      isTrue,
    );
    expect(
      definition.capabilities.whereType<NativeCommandCapability>().single
          .commands.map((c) => c.name).toList(),
      ['goal', 'compact', 'plan', 'help'],
    );
    expect(definition.ui, isA<AgentUiFactory>());
  });
}

/// Satisfies every host port interface for the minimal definition test.
final class _Stub implements
    AgentStorage,
    AgentFileSystem,
    AgentProcessRunner,
    AgentModelCatalog,
    AgentAcpRuntime,
    AgentHookRuntime,
    AgentLocalization,
    AgentLogger {
  @override
  String homeDirectory() => '/tmp';
  @override
  Map<String, Object?>? readJson(String path) => null;
  @override
  void writeJson(String path, Map<String, Object?> value) {}
  @override
  bool exists(String path) => false;
  @override
  String read(String path) => '';
  @override
  void write(String path, String contents) {}
  @override
  List<String> list(String directory) => const [];
  @override
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) =>
      (exitCode: 0, stdout: '', stderr: '');
  @override
  List<Map<String, Object?>> providers(AgentId id) => const [];
  @override
  String? locateAdapter(AgentId id) => null;
  @override
  String renderGlueScript(String hookId, String event, String command) => '';
  @override
  String label(String key) => key;
  @override
  void info(String message) {}
  @override
  void warning(String message) {}
}
