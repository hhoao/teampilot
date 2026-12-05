import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('available port exposes its service', () {
    const service = _FakeService();
    const port = OptionalPort<_FakeService>.available(service);

    expect(port.status, OptionalPortStatus.available);
    expect(port.isAvailable, isTrue);
    expect(port.value, same(service));
    expect(port.require(), same(service));
  });

  test('unavailable ports preserve their distinct reasons', () {
    const unsupported = OptionalPort<_FakeService>.unsupported();
    const missing = OptionalPort<_FakeService>.missingConfiguration();

    expect(unsupported.status, OptionalPortStatus.unsupported);
    expect(missing.status, OptionalPortStatus.missingConfiguration);
    expect(unsupported.value, isNull);
    expect(missing.value, isNull);
    expect(unsupported.isAvailable, isFalse);
    expect(missing.isAvailable, isFalse);
    expect(unsupported.require, throwsStateError);
    expect(missing.require, throwsStateError);
  });
}

final class _FakeService {
  const _FakeService();
}
