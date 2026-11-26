import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('resource request payload is a deep immutable snapshot', () {
    final nested = <String, Object?>{
      'items': <Object?>[
        {'value': 'original'},
      ],
    };
    final payload = <String, Object?>{'nested': nested};
    final request = ResourceRequest(
      id: 'resource',
      kind: ResourceKind.skill,
      payload: payload,
    );
    payload['late'] = true;
    nested['items'] = const [];

    final frozenNested = request.payload['nested'] as Map<String, Object?>;
    final items = frozenNested['items'] as List<Object?>;
    expect(request.payload.containsKey('late'), false);
    expect(items, [
      {'value': 'original'},
    ]);
    expect(() => frozenNested['late'] = true, throwsUnsupportedError);
    expect(() => items.add('late'), throwsUnsupportedError);
  });
}
