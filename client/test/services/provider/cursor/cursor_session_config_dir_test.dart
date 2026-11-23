import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../../support/cursor_warm_tier_manifest_paths.dart';
import '../../../support/in_memory_filesystem.dart';

void main() {
  test(
    'mixed cursor member uses session member home/.cursor as config root',
    () {
      final fs = InMemoryFilesystem();
      final layout = RuntimeLayout(teampilotRoot: '/tp', fs: fs);
      final toolDir = layout.sessionRuntimeToolDir(
        'ws',
        'sess',
        'cursor',
        memberId: 'team-lead',
      );

      expect(
        CursorSessionConfigDir.resolve(
          layout,
          workspaceId: 'ws',
          sessionId: 'sess',
          memberId: 'team-lead',
          teamId: cursorTestTeamId,
        ),
        fs.pathContext.join(toolDir, 'home', '.cursor'),
      );
      expect(
        CursorSessionConfigDir.resolve(
          layout,
          workspaceId: 'ws',
          sessionId: 'sess',
          memberId: 'team-lead',
          teamId: cursorTestTeamId,
        ),
        contains('/sessions/sess/'),
      );
      expect(
        CursorSessionConfigDir.mixedHomeRoot(
          layout,
          workspaceId: 'ws',
          sessionId: 'sess',
          memberId: 'team-lead',
        ),
        fs.pathContext.join(toolDir, 'home'),
      );
    },
  );

  test(
    'standalone cursor uses session toolDir/home/.cursor as config root',
    () {
      final fs = InMemoryFilesystem();
      final layout = RuntimeLayout(teampilotRoot: '/tp', fs: fs);
      final toolDir = layout.sessionRuntimeToolDir('ws', 'sess', 'cursor');

      expect(
        CursorSessionConfigDir.resolve(
          layout,
          workspaceId: 'ws',
          sessionId: 'sess',
        ),
        fs.pathContext.join(toolDir, 'home', '.cursor'),
      );
    },
  );
}
