import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/agent_runtime/acp_launch_plan.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('full access injects the CLI path and full_access approval', () {
    final env = acpLaunchBaseEnvironment(
      baseEnv: const {'HOME': '/home/me'},
      executable: '/opt/doubao',
      securityPolicy: LaunchSecurityPolicy.fullAccess,
    );
    expect(env['HOME'], '/home/me');
    expect(env['TEAMILOT_CLI_EXECUTABLE'], '/opt/doubao');
    expect(env['TEAMILOT_ACP_APPROVAL'], 'full_access');
  });

  test('ask approval uses the enum name and keeps an explicit override', () {
    final env = acpLaunchBaseEnvironment(
      baseEnv: const {
        'TEAMILOT_CLI_EXECUTABLE': '/already',
        'TEAMILOT_ACP_APPROVAL': 'ask_always',
      },
      executable: '/opt/doubao',
      securityPolicy: LaunchSecurityPolicy.ask,
    );
    expect(env['TEAMILOT_CLI_EXECUTABLE'], '/already');
    expect(env['TEAMILOT_ACP_APPROVAL'], 'ask_always');
  });

  test('a non-dangerous approval chip uses its enum name', () {
    final env = acpLaunchBaseEnvironment(
      baseEnv: const {},
      executable: 'doubao',
      securityPolicy: LaunchSecurityPolicy.ask,
    );
    expect(env['TEAMILOT_ACP_APPROVAL'], 'ask');
  });
}
