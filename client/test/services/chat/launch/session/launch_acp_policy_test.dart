import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/launch/session/launch_acp_policy.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('dual-transport CLI follows requested on local/ssh/termux', () {
    for (final target in ['local', 'ssh:box', 'termux:default']) {
      expect(
        resolveAcpOnTarget(
          cli: const AgentId('claude'),
          targetId: target,
          requested: true,
        ),
        isTrue,
        reason: target,
      );
      expect(
        resolveAcpOnTarget(
          cli: const AgentId('claude'),
          targetId: target,
          requested: false,
        ),
        isFalse,
        reason: target,
      );
    }
  });

  test('ACP-only CLIs are forced when the target supports ACP', () {
    for (final cli in [
      const AgentId('gemini'),
      const AgentId('codebuddy'),
      const AgentId('qoder'),
      const AgentId('antigravity'),
      const AgentId('grok'),
    ]) {
      expect(
        resolveAcpOnTarget(cli: cli, targetId: 'ssh:box', requested: false),
        isTrue,
        reason: cli.value,
      );
      expect(
        acpAvailabilityFor(cli: cli, targetId: 'ssh:box'),
        AcpAvailability.forced,
        reason: cli.value,
      );
    }
  });

  test('WSL has no exec channel', () {
    expect(
      acpAvailabilityFor(cli: const AgentId('gemini'), targetId: 'wsl:Ubuntu'),
      AcpAvailability.unsupported,
    );
    expect(
      resolveAcpOnTarget(
        cli: const AgentId('claude'),
        targetId: 'wsl:Ubuntu',
        requested: true,
      ),
      isFalse,
    );
  });

  test('CLI without ACP is unsupported', () {
    expect(
      resolveAcpOnTarget(
        cli: const AgentId('flashskyai'),
        targetId: 'local',
        requested: true,
      ),
      isFalse,
    );
    expect(
      resolveAcpOnTarget(cli: null, targetId: 'local', requested: true),
      isFalse,
    );
  });

  test('canChooseAcpTransport is true only for optional', () {
    expect(
      canChooseAcpTransport(cli: const AgentId('claude'), targetId: 'ssh:box'),
      isTrue,
    );
    expect(
      canChooseAcpTransport(cli: const AgentId('gemini'), targetId: 'ssh:box'),
      isFalse,
    );
    expect(
      canChooseAcpTransport(
        cli: const AgentId('claude'),
        targetId: 'wsl:Ubuntu',
      ),
      isFalse,
    );
  });

  test('acpForcedByCli is capability-only', () {
    expect(acpForcedByCli(const AgentId('gemini')), isTrue);
    expect(acpForcedByCli(const AgentId('antigravity')), isTrue);
    expect(acpForcedByCli(const AgentId('grok')), isTrue);
    expect(acpForcedByCli(const AgentId('claude')), isFalse);
    expect(acpForcedByCli(null), isFalse);
  });
}
