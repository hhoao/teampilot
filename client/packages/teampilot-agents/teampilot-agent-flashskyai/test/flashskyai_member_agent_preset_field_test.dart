import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_flashskyai/teampilot_agent_flashskyai.dart';

void main() {
  test('contributor owns subtitle and catalog field', () {
    const capability = FlashskyaiMemberAgentPresetCapability();
    expect(capability.subtitleKey, 'flashskyai.memberPresetSubtitle');
    expect(
      capability.buildField(
        MemberAgentPresetFieldProps(
          agent: 'general-purpose',
          userAgentIds: const ['custom-agent'],
          onAgentChanged: (_) {},
          selectHintText: 'Select agent',
          agentTypeHintText: '',
          customIdHintText: 'Custom id',
          noneLabel: 'None',
          customLabel: 'Custom',
        ),
      ),
      isA<FlashskyaiMemberAgentPresetField>(),
    );
  });

  testWidgets('catalog field renders package-owned builtin labels', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlashskyaiMemberAgentPresetField(
            props: MemberAgentPresetFieldProps(
              agent: 'general-purpose',
              userAgentIds: const ['custom-agent'],
              onAgentChanged: (_) {},
              selectHintText: 'Select agent',
              agentTypeHintText: '',
              customIdHintText: 'Custom id',
              noneLabel: 'None',
              customLabel: 'Custom',
            ),
          ),
        ),
      ),
    );

    expect(find.text('general-purpose · inherit'), findsOneWidget);
  });
}
