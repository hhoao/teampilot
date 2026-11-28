import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/chat/team_bus/mcp/teammate_bus_mcp_gateway.dart';
import 'package:teampilot/services/chat/team_bus/mcp/teammate_bus_mcp_handler.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/team_bus/remote/remote_bus_binding_resolver.dart';
import 'package:teampilot/services/chat/team_bus/remote/remote_bus_mount.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot_common/agent_id.dart';

import 'support/fake_member_launcher.dart';
import 'support/fake_reverse_tunnel.dart';

void main() {
  late TeamBus bus;
  late TeammateBusMcpGateway gateway;
  final openedTunnels = <FakeReverseTunnel>[];
  late RemoteBusMount mount;

  RemoteBusBindingResolver makeResolver() {
    var nextPort = 51000;
    mount = RemoteBusMount.testing(
      httpBusPort: gateway.mcpEndpoint.port,
      rawSocketPort: gateway.rawSocketPort,
      token: gateway
          .register(
            sessionId: 'sess-test',
            handler: TeammateBusMcpHandler(bus: bus),
          )
          .token,
      tunnelFactory: () {
        final tunnel = FakeReverseTunnel(port: nextPort++);
        openedTunnels.add(tunnel);
        return tunnel;
      },
      storageFs: LocalFilesystem(),
      remoteRun: (cmd) async => cmd.contains('socat') ? '/usr/bin/socat' : '',
      arch: 'linux-x64',
    );
    return RemoteBusBindingResolver(
      registry: AgentCatalog.instance.executionCapabilities,
    );
  }

  setUp(() async {
    bus = TeamBus(launcher: FakeMemberLauncher());
    gateway = TeammateBusMcpGateway();
    await gateway.ensureStarted();
    openedTunnels.clear();
  });
  tearDown(() async {
    await mount.close();
    await gateway.unregister('sess-test');
  });

  test(
    'remote long-blocking member → relay binding at the MCP tunnel port',
    () async {
      final resolver = makeResolver();
      final binding = await resolver.bindMember(
        mount: mount,
        memberId: 'worker',
        cli: const AgentId('claude'),
      );
      expect(binding.mcpRelayArgv, isNotNull);
      expect(binding.mcpRawTunnelPort, openedTunnels.first.port);
      expect(binding.idleHttpTunnelPort, openedTunnels.last.port);
      expect(binding.idleHttpTunnelPort, isNot(binding.mcpRawTunnelPort));

      final cfg = buildMemberBusMcpConfig(
        memberId: 'worker',
        localEndpoint: gateway.mcpEndpoint,
        sessionId: 'sess-test',
        longBlocking: true,
        remote: binding,
      );
      final args = (cfg['args'] as List).join(' ');
      expect(args, contains('TCP:127.0.0.1:${binding.mcpRawTunnelPort}'));
      expect(args, isNot(contains('${gateway.mcpEndpoint.port}')));
    },
  );

  test('remote cursor member → HTTP-over-tunnel binding (no relay)', () async {
    final resolver = makeResolver();
    final binding = await resolver.bindMember(
      mount: mount,
      memberId: 'cur',
      cli: const AgentId('cursor'),
    );
    expect(binding.mcpRelayArgv, isNull);
    final cfg = buildMemberBusMcpConfig(
      memberId: 'cur',
      localEndpoint: gateway.mcpEndpoint,
      sessionId: 'sess-test',
      longBlocking: false,
      remote: binding,
    );
    expect(cfg['url'], 'http://127.0.0.1:${binding.mcpHttpTunnelPort}/mcp');
  });

  test('same mount binds multiple members', () async {
    final resolver = makeResolver();
    final a = await resolver.bindMember(
      mount: mount,
      memberId: 'a',
      cli: const AgentId('claude'),
    );
    final b = await resolver.bindMember(
      mount: mount,
      memberId: 'b',
      cli: const AgentId('claude'),
    );
    expect(a.mcpRawTunnelPort, isNot(b.mcpRawTunnelPort));
    expect(a.idleHttpTunnelPort, isNot(b.idleHttpTunnelPort));
  });

  test('closing the mount tears down its tunnels (tab dispose path)', () async {
    final resolver = makeResolver();
    await resolver.bindMember(
      mount: mount,
      memberId: 'worker',
      cli: const AgentId('claude'),
    );
    await mount.close();
    for (final tunnel in openedTunnels) {
      expect(tunnel.closed, isTrue);
    }
  });
}
