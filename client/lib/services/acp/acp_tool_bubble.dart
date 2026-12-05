import 'dart:convert';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Tool identity the ACP chat stores after the owning agent has mapped it.
class AcpToolBubble {
  const AcpToolBubble({
    required this.toolName,
    required this.category,
    this.args,
  });

  final String toolName;
  final Map<String, Object?>? args;
  final AiToolCallCategory category;
}

/// Applies one agent's [AcpToolCallMapper] and category resolver.
///
/// There is no shared name list. A missing mapper, or a call that mapper
/// declines, stays [AiToolCallCategory.other] and shows the tool title.
class AcpToolBubbleAdapter {
  const AcpToolBubbleAdapter({required this.category, this.mapper});

  factory AcpToolBubbleAdapter.forAgent({
    AcpToolCallMapper? mapper,
    AiHistoryCapability? history,
  }) {
    return AcpToolBubbleAdapter(
      mapper: mapper,
      category: history?.categoryResolver ?? defaultToolCallCategoryResolver,
    );
  }

  final AcpToolCallMapper? mapper;
  final AiToolCallCategoryResolver category;

  AcpToolBubble adapt({
    required String name,
    String? title,
    Map<String, Object?>? args,
  }) {
    final mapped = mapper?.mapToolCall(name: name, title: title, args: args);
    if (mapped == null) {
      final titled = title?.trim() ?? '';
      final named = name.trim();
      return AcpToolBubble(
        toolName: titled.isNotEmpty ? titled : named,
        args: args,
        category: AiToolCallCategory.other,
      );
    }
    final toolArgs = mapped.args ?? args;
    return AcpToolBubble(
      toolName: mapped.toolName,
      args: toolArgs,
      category: category.resolve(_part(mapped.toolName, toolArgs)),
    );
  }

  /// Rewrites stored ACP parts through this agent's mapper.
  ///
  /// Returns [messages] itself when nothing changes.
  List<AiMessage> refineMessages(List<AiMessage> messages) {
    var changed = false;
    final next = <AiMessage>[];
    for (final message in messages) {
      if (message.role != AiRole.assistant) {
        next.add(message);
        continue;
      }
      var partChanged = false;
      final parts = <AiMessagePart>[];
      for (final part in message.parts) {
        if (part is! AiToolCallPart) {
          parts.add(part);
          continue;
        }
        // A mapper that declines leaves the stored part alone. Forcing
        // `other` here would strip a card the transcript already classified,
        // such as a TodoWrite written without `args.variant`.
        final mapped = mapper?.mapToolCall(
          name: part.toolName,
          title: part.toolName,
          args: part.args,
        );
        if (mapped == null) {
          parts.add(part);
          continue;
        }
        final toolArgs = mapped.args ?? part.args;
        final resolved = category.resolve(_part(mapped.toolName, toolArgs));
        if (mapped.toolName == part.toolName &&
            resolved == part.category &&
            _sameArgs(toolArgs, part.args)) {
          parts.add(part);
          continue;
        }
        partChanged = true;
        parts.add(
          part.copyWith(
            toolName: mapped.toolName,
            args: toolArgs,
            category: resolved,
          ),
        );
      }
      if (!partChanged) {
        next.add(message);
        continue;
      }
      changed = true;
      next.add(message.copyWith(parts: parts));
    }
    return changed ? next : messages;
  }
}

/// Decodes ACP `rawInput` without deciding which tool it is.
///
/// A JSON object is kept. Any other non-empty text is stored as `input` so
/// the owning agent can interpret it. Kind-based keys such as `command` or
/// `file_path` are not invented here.
Map<String, Object?>? acpToolArgsFromInput({
  required String name,
  String? inputText,
}) {
  final text = inputText?.trim();
  if (text == null || text.isEmpty) return null;
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map) return Map<String, Object?>.from(decoded);
  } on FormatException {
    // Plain tool text, not a JSON object.
  }
  return {'input': text};
}

AiToolCallPart _part(String toolName, Map<String, Object?>? args) {
  return AiToolCallPart(toolCallId: 'acp', toolName: toolName, args: args);
}

bool _sameArgs(Map<String, Object?>? left, Map<String, Object?>? right) {
  if (identical(left, right)) return true;
  if (left == null || right == null) return left == null && right == null;
  if (left.length != right.length) return false;
  for (final entry in left.entries) {
    if (right[entry.key] != entry.value) return false;
  }
  return true;
}
