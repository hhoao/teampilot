import 'package:acpd/acpd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart';

void main() {
  const translator = GeminiAcpTranslator();

  test('flag candidates list acp then experimental-acp', () {
    expect(translator.flagCandidates, ['--acp', '--experimental-acp']);
  });

  test('aborted internal error with suppress maps to cancelled', () {
    final error = _FakeJsonRpcError(
      code: -32603,
      data: {'details': 'This operation was aborted'},
    );
    expect(
      translator.translateStopError(error, suppressAbort: true),
      acpStopCancelled,
    );
  });

  test('aborted internal error without suppress is surfaced', () {
    final error = _FakeJsonRpcError(
      code: -32603,
      data: {'details': 'The user aborted a request'},
    );
    final output = translator.translateStopError(error, suppressAbort: false);
    expect(output, isNot(acpStopCancelled));
    expect(output, contains('-32603'));
  });

  test('non-aborted error passes through with code', () {
    final error = _FakeJsonRpcError(code: -32000, data: {'details': 'boom'});
    final output = translator.translateStopError(error, suppressAbort: true);
    expect(output, isNot(acpStopCancelled));
    expect(output, contains('boom'));
  });

  test('permission response nests the ACP outcome envelope', () {
    expect(
      translator.encodePermissionResponse(
        const PermissionSelected(optionId: 'always-1'),
      ),
      {
        'outcome': {'outcome': 'selected', 'optionId': 'always-1'},
      },
    );
    expect(translator.encodePermissionResponse(const PermissionCancelled()), {
      'outcome': {'outcome': 'cancelled'},
    });
  });

  test('agents without a private run-end frame keep the default', () {
    expect(translator.reportsOutOfTurnRunEnd, isFalse);
    expect(
      translator.translateOutOfTurnRunEnd({'sessionUpdate': 'session_end'}),
      isNull,
    );
  });
}

class _FakeJsonRpcError extends RpcError {
  _FakeJsonRpcError({required super.code, super.data}) : super(message: '');
}
