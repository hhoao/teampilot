import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/widgets.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../io/local_filesystem.dart';
import '../../terminal/terminal_session.dart';

typedef TerminalSessionFactory =
    TerminalSession Function({required String executable, int scrollbackLines});

TerminalSession defaultTerminalSessionFactory({
  required String executable,
  int scrollbackLines = 10000,
}) {
  return TerminalSession(
    executable: executable,
    fs: LocalFilesystem(),
    scrollbackLines: scrollbackLines,
  );
}

typedef PostFrameScheduler = void Function(VoidCallback callback);
typedef SshActiveProfileResolver = SshProfile? Function();
typedef SshProfileByIdResolver = SshProfile? Function(String profileId);
typedef CliExecutableResolver = String Function(AgentIdentityRef cli);
