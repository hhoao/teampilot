import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/widgets.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../terminal/terminal_session.dart';

typedef TerminalSessionFactory =
    TerminalSession Function({required String executable, int scrollbackLines});

typedef PostFrameScheduler = void Function(VoidCallback callback);
typedef SshActiveProfileResolver = SshProfile? Function();
typedef SshProfileByIdResolver = SshProfile? Function(String profileId);
typedef CliExecutableResolver = String Function(AgentId cli);
