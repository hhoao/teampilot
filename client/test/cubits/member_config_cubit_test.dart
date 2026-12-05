import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/member_config_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot/services/cli/member_config/member_config_detail.dart';
import 'package:teampilot/services/cli/member_config/member_config_inspector.dart';
import 'package:teampilot/services/io/local_filesystem.dart';

import '../support/in_memory_filesystem.dart';
import '../support/test_agent_catalog.dart';

// Passes explicit non-null deps so the super constructor never reads
// RuntimeStorageContext.current or AppStorage — the fake overrides inspect()
// so none of the injected objects are actually used.
class _FakeInspector extends MemberConfigInspector {
  _FakeInspector(this._result, {this.throwIt = false})
    : super(
        fs: LocalFilesystem(),
        layout: RuntimeLayout(
          teampilotRoot: '/tmp/fake',
          fs: LocalFilesystem(),
        ),
        registry: TestAgentCatalog(),
        storage: fakeHomeStorage(),
      );

  final MemberConfigDetail _result;
  final bool throwIt;

  @override
  Future<MemberConfigDetail> inspect({
    required String workspaceId,
    required String sessionId,
    required TeamProfile team,
    required TeamMemberConfig member,
    RuntimeContext? workContext,
    List<CliPreset> globalPresets = const [],
    bool preferExpectedRuntimeDir = false,
  }) async {
    if (throwIt) throw StateError('boom');
    return _result;
  }
}

const _member = TeamMemberConfig(id: 'm1', name: 'Backend');
const _team = TeamProfile(
  id: 't',
  name: 'T',
  cli: AgentId('claude'),
  members: [_member],
);

void main() {
  test('emits loading then loaded', () async {
    final cubit = MemberConfigCubit(
      registry: AgentCatalog.instance,
      inspector: _FakeInspector(
        const MemberConfigDetail(
          cli: AgentId('claude'),
          sourceLayer: MemberConfigSourceLayer.team,
          resolvedDir: '/x',
        ),
      ),
      storage: fakeHomeStorage(),
    );
    final states = <MemberConfigStatus>[];
    cubit.stream.listen((s) => states.add(s.status));

    await cubit.load(
      workspaceId: 'p1',
      sessionId: 's1',
      team: _team,
      member: _member,
    );

    expect(cubit.state.status, MemberConfigStatus.loaded);
    expect(cubit.state.detail?.resolvedDir, '/x');
    expect(states.first, MemberConfigStatus.loading);
  });

  test('emits error when inspector throws', () async {
    final cubit = MemberConfigCubit(
      registry: AgentCatalog.instance,
      inspector: _FakeInspector(
        const MemberConfigDetail(cli: AgentId('claude')),
        throwIt: true,
      ),
      storage: fakeHomeStorage(),
    );
    await cubit.load(
      workspaceId: 'p1',
      sessionId: 's1',
      team: _team,
      member: _member,
    );
    expect(cubit.state.status, MemberConfigStatus.error);
  });
}
