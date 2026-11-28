import 'package:teampilot/services/chat/launch/session/launch_acp_policy.dart';

/// Builds a [MemberAcpSeed] from per-CLI overrides; missing CLIs stay ACP-on.
MemberAcpSeed memberAcpSeedOf(Map<String, bool> overrides) =>
    (cli) => overrides[cli.value] ?? true;
