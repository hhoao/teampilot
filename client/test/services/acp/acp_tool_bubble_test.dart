import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/acp/acp_tool_bubble.dart';
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';
import 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  final shared = AcpToolBubbleAdapter(
    shell: _Shared.shell,
    file: _Shared.file,
    edit: _Shared.edit,
    category: _Shared.category,
  );
  final cursor = AcpToolBubbleAdapter(
    shell: _Cursor.shell,
    file: _Cursor.file,
    edit: _Cursor.edit,
    category: _Cursor.category,
  );
  final opencode = AcpToolBubbleAdapter(
    shell: _Opencode.shell,
    file: _Opencode.file,
    edit: _Opencode.edit,
    category: _Opencode.category,
  );
  final antigravity = AcpToolBubbleAdapter(
    shell: _Antigravity.shell,
    file: _Antigravity.file,
    edit: _Antigravity.edit,
    category: _Antigravity.category,
  );

  group('shared agents (Claude, Codex, Gemini, Grok, CodeBuddy, Qoder)', () {
    test('execute kind with a command arg becomes a shell card', () {
      final bubble = shared.adapt(
        name: 'execute',
        title: 'Run tests',
        args: const {'command': 'dart test'},
      );

      expect(bubble.category, AiToolCallCategory.command);
      expect(_shell(shared, bubble)!.command, 'dart test');
      expect(_shell(shared, bubble)!.description, 'Run tests');
    });

    test('a stored command title becomes a shell card', () {
      const command =
          'cd /home/hhoa/git/hhoa/teampilot/client/packages/flutter_alacritty && cat .gitmodules';
      final bubble = shared.adapt(name: command, title: command);

      expect(bubble.category, AiToolCallCategory.command);
      expect(_shell(shared, bubble)!.command, command);
    });

    test('read kind accepts path and file_path', () {
      final bubble = shared.adapt(
        name: 'read',
        title: 'Read file',
        args: const {'path': 'lib/main.dart'},
      );

      expect(bubble.category, AiToolCallCategory.read);
      expect(_file(shared, bubble)!.path, 'lib/main.dart');
    });

    test('edit kind with old and new text becomes an edit card', () {
      final bubble = shared.adapt(
        name: 'edit',
        title: 'Edit file',
        args: const {
          'file_path': 'lib/main.dart',
          'old_string': 'a',
          'new_string': 'b',
        },
      );

      expect(bubble.category, AiToolCallCategory.edit);
      expect(_edit(shared, bubble), isNotNull);
    });

    test('Qoder native Bash and Agent names stay on their bubbles', () {
      final bash = shared.adapt(
        name: 'Bash',
        title: 'list modules',
        args: const {'command': 'ls'},
      );
      final agent = shared.adapt(
        name: 'Agent',
        title: 'Explore repository',
        args: const {'description': 'Explore repository'},
      );

      expect(_shell(shared, bash)!.command, 'ls');
      expect(agent.toolName, 'Agent');
      expect(agent.category, AiToolCallCategory.subagent);
    });

    test('a prose title is not rewritten into a shell command', () {
      final bubble = shared.adapt(name: 'other', title: 'read file');

      expect(bubble.toolName, 'read file');
      expect(bubble.category, AiToolCallCategory.other);
      expect(_shell(shared, bubble), isNull);
    });
  });

  group('Cursor', () {
    test('Shell and StrReplace keep Cursor tool names', () {
      final shell = cursor.adapt(
        name: 'execute',
        title: 'Shell',
        args: const {'command': 'pwd', 'description': 'pwd'},
      );
      final edit = cursor.adapt(
        name: 'edit',
        title: 'StrReplace',
        args: const {'path': 'a.dart', 'old_string': 'a', 'new_string': 'b'},
      );

      expect(shell.toolName, 'Shell');
      expect(_shell(cursor, shell)!.command, 'pwd');
      expect(edit.toolName, 'StrReplace');
      expect(_edit(cursor, edit), isNotNull);
    });

    test('execute without a native name still opens a shell card', () {
      final bubble = cursor.adapt(name: 'execute', title: 'cd client && ls');

      expect(_shell(cursor, bubble)!.command, 'cd client && ls');
    });
  });

  group('OpenCode', () {
    test('camelCase edit args open an edit card', () {
      final bubble = opencode.adapt(
        name: 'edit',
        title: 'edit',
        args: const {
          'filePath': 'lib/main.dart',
          'oldString': 'a',
          'newString': 'b',
        },
      );

      expect(_edit(opencode, bubble), isNotNull);
    });

    test('read path is copied onto file_path so the file card matches', () {
      final bubble = opencode.adapt(
        name: 'read',
        title: 'read',
        args: const {'path': 'lib/main.dart'},
      );

      expect(_file(opencode, bubble)!.path, 'lib/main.dart');
    });

    test('execute is mapped onto a shell name OpenCode accepts', () {
      final bubble = opencode.adapt(
        name: 'execute',
        title: 'Run',
        args: const {'command': 'pwd'},
      );

      expect(bubble.toolName.toLowerCase(), isNot('execute'));
      expect(_shell(opencode, bubble)!.command, 'pwd');
    });
  });

  group('Antigravity', () {
    test('view_file and run_command keep their native names', () {
      final read = antigravity.adapt(
        name: 'other',
        title: 'view_file',
        args: const {'AbsolutePath': '/tmp/a.dart'},
      );
      final shell = antigravity.adapt(
        name: 'execute',
        title: 'run_command',
        args: const {'CommandLine': 'pwd'},
      );

      expect(read.toolName, 'view_file');
      expect(_file(antigravity, read)!.path, '/tmp/a.dart');
      expect(shell.toolName, 'run_command');
      expect(_shell(antigravity, shell)!.command, 'pwd');
    });

    test('replace_file_content opens an edit card', () {
      final bubble = antigravity.adapt(
        name: 'edit',
        title: 'replace_file_content',
        args: const {
          'TargetFile': 'a.dart',
          'TargetContent': 'a',
          'ReplacementContent': 'b',
        },
      );

      expect(bubble.toolName, 'replace_file_content');
      expect(_edit(antigravity, bubble), isNotNull);
    });
  });

  test('forHistory uses each agent history capability', () {
    final sharedHistories = [
      ClaudeAiHistoryCapability(),
      CodexAiHistoryCapability(),
      const GeminiAiHistoryCapability(),
      const GrokAiHistoryCapability(),
      const CodebuddyAiHistoryCapability(),
      const QoderAiHistoryCapability(),
      const QoderAiHistoryCapability(flavor: QoderFlavor.cn),
    ];
    for (final history in sharedHistories) {
      final bubble = AcpToolBubbleAdapter.forHistory(history).adapt(
        name: 'execute',
        title: 'Run tests',
        args: const {'command': 'dart test'},
      );
      expect(bubble.toolName, 'bash', reason: history.runtimeType.toString());
      expect(bubble.category, AiToolCallCategory.command);
    }

    final cursor = AcpToolBubbleAdapter.forHistory(
      CursorAiHistoryCapability(),
    ).adapt(name: 'execute', title: 'Shell', args: const {'command': 'pwd'});
    expect(cursor.toolName, 'Shell');

    final opencode = AcpToolBubbleAdapter.forHistory(
      OpencodeAiHistoryCapability(),
    ).adapt(name: 'execute', title: 'Run', args: const {'command': 'pwd'});
    expect(opencode.toolName.toLowerCase(), isNot('execute'));
    expect(opencode.toolName, 'bash');

    final antigravity =
        AcpToolBubbleAdapter.forHistory(
          const AntigravityAiHistoryCapability(),
        ).adapt(
          name: 'other',
          title: 'view_file',
          args: const {'AbsolutePath': '/tmp/a.dart'},
        );
    expect(antigravity.toolName, 'view_file');
    expect(antigravity.category, AiToolCallCategory.read);
  });

  test('plain execute input becomes a command arg', () {
    expect(acpToolArgsFromInput(name: 'execute', inputText: 'dart test'), {
      'command': 'dart test',
    });
    expect(acpToolArgsFromInput(name: 'read', inputText: '/tmp/file.dart'), {
      'file_path': '/tmp/file.dart',
      'path': '/tmp/file.dart',
    });
    expect(
      acpToolArgsFromInput(name: 'execute', inputText: '{"command":"pwd"}'),
      {'command': 'pwd'},
    );
  });
}

AiShellToolTarget? _shell(AcpToolBubbleAdapter adapter, AcpToolBubble bubble) {
  return adapter.shell.resolve(_part(bubble));
}

AiToolFileTarget? _file(AcpToolBubbleAdapter adapter, AcpToolBubble bubble) {
  return adapter.file.resolve(_part(bubble));
}

AiEditToolTarget? _edit(AcpToolBubbleAdapter adapter, AcpToolBubble bubble) {
  return adapter.edit.resolve(_part(bubble));
}

AiToolCallPart _part(AcpToolBubble bubble) => AiToolCallPart(
  toolCallId: 't',
  toolName: bubble.toolName,
  args: bubble.args,
  category: bubble.category,
);

abstract final class _Shared {
  static final shell = const SharedToolCallResolvers().shellResolver;
  static final file = const SharedToolCallResolvers().fileResolver;
  static final edit = const SharedToolCallResolvers().editResolver;
  static final category = const SharedToolCallResolvers().categoryResolver;
}

abstract final class _Cursor {
  static final shell = const CursorToolCallResolvers().shellResolver;
  static final file = const CursorToolCallResolvers().fileResolver;
  static final edit = const CursorToolCallResolvers().editResolver;
  static final category = const CursorToolCallResolvers().categoryResolver;
}

abstract final class _Opencode {
  static final shell = const OpencodeToolCallResolvers().shellResolver;
  static final file = const OpencodeToolCallResolvers().fileResolver;
  static final edit = const OpencodeToolCallResolvers().editResolver;
  static final category = const OpencodeToolCallResolvers().categoryResolver;
}

abstract final class _Antigravity {
  static final shell = AntigravityToolCallResolvers.instance.shellResolver;
  static final file = AntigravityToolCallResolvers.instance.fileResolver;
  static final edit = AntigravityToolCallResolvers.instance.editResolver;
  static final category =
      AntigravityToolCallResolvers.instance.categoryResolver;
}
