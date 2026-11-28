import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/resource/cli_resource_provisioner.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('ResourceMaterializationResult freezes diagnostic collections', () {
    const diagnostic = ResourceAssemblyDiagnostic(
      severity: ResourceAssemblyDiagnosticSeverity.warning,
      resourceKind: ResourceContributionKind.hook,
      cli: AgentId('cursor'),
      providerId: 'hook-materializer',
      message: 'optional hook skipped',
    );
    final result = ResourceMaterializationResult(
      kind: ResourceContributionKind.hook,
      attempted: true,
      warnings: ['optional hook skipped'],
      diagnostics: [diagnostic],
    );

    expect(() => result.warnings.add('late mutation'), throwsUnsupportedError);
    expect(() => result.diagnostics.add(diagnostic), throwsUnsupportedError);
  });
}
