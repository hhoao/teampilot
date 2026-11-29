import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('HeadlessLaunchContext exposes its fields verbatim', () {
    const ctx = HeadlessLaunchContext(
      prompt: 'hi',
      model: 'sonnet',
      effort: 'high',
      configDir: '/tmp/cfg',
      workingDirectory: '/repo',
      expectJson: true,
    );
    expect(ctx.prompt, 'hi');
    expect(ctx.model, 'sonnet');
    expect(ctx.effort, 'high');
    expect(ctx.configDir, '/tmp/cfg');
    expect(ctx.workingDirectory, '/repo');
    expect(ctx.expectJson, isTrue);
  });

  test('HeadlessLaunchContext exposes isolated launch inputs', () {
    const ctx = HeadlessLaunchContext(
      prompt: 'x',
      model: 'm',
      effort: '',
      configDir: '/tmp/config',
      workingDirectory: '/repo',
      additionalDirectories: ['/repo/shared'],
      resumeSessionId: 'session-1',
    );
    expect(ctx.additionalDirectories, ['/repo/shared']);
    expect(ctx.resumeSessionId, 'session-1');
  });

  test('HeadlessConfigFile holds relative path and contents', () {
    const f = HeadlessConfigFile(relativePath: 'settings.json', contents: '{}');
    expect(f.relativePath, 'settings.json');
    expect(f.contents, '{}');
  });

  test('headless provisioning defaults to ready', () {
    const result = HeadlessProvisionResult();

    expect(result.status, HeadlessProvisionStatus.ready);
    expect(result.warnings, isEmpty);
  });

  test('headless provisioning exposes every readiness semantic', () {
    for (final status in HeadlessProvisionStatus.values) {
      final result = HeadlessProvisionResult(status: status);

      expect(result.status, status);
    }
  });

  test('headless warnings do not determine readiness', () {
    const ready = HeadlessProvisionResult(warnings: ['diagnostic-only']);
    const missing = HeadlessProvisionResult(
      status: HeadlessProvisionStatus.credentialsMissing,
    );

    expect(ready.status, HeadlessProvisionStatus.ready);
    expect(missing.status, HeadlessProvisionStatus.credentialsMissing);
    expect(missing.warnings, isEmpty);
  });
}
