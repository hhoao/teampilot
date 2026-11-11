import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('LaunchSecurityPolicy presets and value equality', () {
    const a = LaunchSecurityPolicy();
    const b = LaunchSecurityPolicy();
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, LaunchSecurityPolicy.fullAccess);
    expect(
      LaunchSecurityPolicy.cliDefault.approval,
      LaunchApprovalPolicy.cliDefault,
    );
    expect(LaunchSecurityPolicy.ask.approval, LaunchApprovalPolicy.ask);
    expect(
      LaunchSecurityPolicy.askReadOnlyTrusted.sandbox,
      LaunchSandboxPolicy.readOnly,
    );
  });

  test('requiresDangerousExecution reflects the full-access default', () {
    expect(const LaunchSecurityPolicy().requiresDangerousExecution, isTrue);
    expect(LaunchSecurityPolicy.ask.requiresDangerousExecution, isFalse);
  });

  test('copyWith overrides a single dimension', () {
    const base = LaunchSecurityPolicy();
    final changed = base.copyWith(approval: LaunchApprovalPolicy.ask);
    expect(changed.approval, LaunchApprovalPolicy.ask);
    expect(changed.sandbox, base.sandbox);
    expect(changed.requiresDangerousExecution, isFalse);
  });

  test('acp permission json round-trips ask', () {
    expect(acpPermissionToJson(LaunchSecurityPolicy.ask), 'ask');
    expect(acpPermissionToJson(const LaunchSecurityPolicy()), isNull);
    expect(acpPermissionFromJson('ask'), LaunchSecurityPolicy.ask);
    expect(acpPermissionFromJson(null), LaunchSecurityPolicy.fullAccess);
  });
}
