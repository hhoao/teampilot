import 'dart:convert';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:ai_message_ui/src/search/grep_tool_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const pattern =
      'onModelCascadeSelected|discardPersonalAcpRuntime|restartWorkspaceSession';

  Widget harness(AiToolCallPart part) {
    return MaterialApp(
      home: Scaffold(
        body: AiMessageStringsScope(
          strings: const AiMessageStrings(
            searchContent: '搜索内容',
            searchContentRunning: '正在搜索内容',
            toolInput: '输入',
            toolResponse: '响应',
          ),
          child: AiToolCallPartView(part: part),
        ),
      ),
    );
  }

  testWidgets('collapsed grep row names the pattern and hides the panel', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        AiToolCallPart(
          toolCallId: 'g1',
          toolName: 'grep',
          category: AiToolCallCategory.read,
          status: AiToolCallStatus.complete,
          args: {
            'variant': 'Grep',
            'pattern': pattern,
            'path':
                '/home/hhoa/git/hhoa/teampilot/client/lib/pages/chat/session_chat_compose_section.dart',
            '-A': 25,
            '-B': 15,
            '-n': true,
            'head_limit': 200,
            'output_mode': 'content',
          },
          result: {
            'type': 'GrepSearch',
            'stdout': utf8.encode('662-\n                floating: true,'),
          },
        ),
      ),
    );

    expect(find.textContaining('搜索内容'), findsOneWidget);
    expect(find.textContaining('onModelCascadeSelected'), findsOneWidget);
    expect(find.text('输入'), findsNothing);
    expect(find.text('响应'), findsNothing);
    expect(find.textContaining('已使用工具'), findsNothing);
    expect(find.textContaining('variant'), findsNothing);
  });

  testWidgets('expanded grep shows input JSON and decoded response text', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const AiToolCallPart(
          toolCallId: 'g1',
          toolName: 'grep',
          status: AiToolCallStatus.complete,
          args: {
            'variant': 'Grep',
            'pattern': 'floating',
            'path': '/tmp/session_chat_compose_section.dart',
            'head_limit': 200,
          },
          result: {
            'type': 'GrepSearch',
            'stdout': [
              54,
              54,
              50,
              45,
              10,
              102,
              108,
              111,
              97,
              116,
              105,
              110,
              103,
            ],
          },
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();

    expect(find.text('输入'), findsOneWidget);
    expect(find.text('响应'), findsOneWidget);
    expect(find.textContaining('"pattern": "floating"'), findsOneWidget);
    expect(
      find.textContaining('"path": "/tmp/session_chat_compose_section.dart"'),
      findsOneWidget,
    );
    expect(find.textContaining('"head_limit": 200'), findsOneWidget);
    expect(find.textContaining('variant'), findsNothing);
    expect(find.textContaining('662-'), findsOneWidget);
    expect(find.textContaining('floating'), findsWidgets);
    expect(find.textContaining('[54, 54, 50'), findsNothing);
  });

  test('a tool that is not grep does not resolve', () {
    expect(
      resolveGrepToolTarget(
        const AiToolCallPart(
          toolCallId: 'g',
          toolName: 'enum HookEvent',
          args: {'pattern': 'enum HookEvent'},
        ),
      ),
      isNull,
    );
  });
}
