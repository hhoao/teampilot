import 'package:ai_message_core/ai_message_core.dart';

import 'tool_call_fold_scope.dart';

/// Render tree nodes after consecutive-part grouping (assistant-ui GroupedParts).
sealed class AiRenderNode {
  const AiRenderNode();

  /// Number of source parts this node spans, used to slice parts by node.
  int get partCount;
}

final class AiRenderPart extends AiRenderNode {
  const AiRenderPart(this.part);

  final AiMessagePart part;

  @override
  int get partCount => 1;
}

final class AiRenderToolGroup extends AiRenderNode {
  const AiRenderToolGroup(this.tools);

  final List<AiToolCallPart> tools;

  @override
  int get partCount => tools.length;
}

final class AiRenderReasoningGroup extends AiRenderNode {
  const AiRenderReasoningGroup(this.parts);

  final List<AiReasoningPart> parts;

  @override
  int get partCount => parts.length;
}

final class AiRenderChainOfThought extends AiRenderNode {
  const AiRenderChainOfThought(this.parts);

  final List<AiMessagePart> parts;

  @override
  int get partCount => parts.length;
}

/// Groups reasoning/tool runs into chain-of-thought nodes; text stays outside.
/// Tool calls fold only when [shouldFold] allows (null folds everything);
/// unfolded tool calls split the run like text.
List<AiRenderNode> groupMessageParts(
  List<AiMessagePart> parts, {
  AiToolCallFoldPredicate? shouldFold,
}) {
  final out = <AiRenderNode>[];
  var i = 0;
  bool isChainPart(AiMessagePart p) =>
      p is AiReasoningPart ||
      (p is AiToolCallPart && (shouldFold == null || shouldFold(p)));
  while (i < parts.length) {
    if (isChainPart(parts[i])) {
      final run = <AiMessagePart>[];
      while (i < parts.length && isChainPart(parts[i])) {
        run.add(parts[i]);
        i++;
      }
      out.add(AiRenderChainOfThought(run));
      continue;
    }
    out.add(AiRenderPart(parts[i]));
    i++;
  }
  return out;
}

/// Groups consecutive tool-call / reasoning parts the way assistant-ui does.
List<AiRenderNode> groupConsecutiveParts(List<AiMessagePart> parts) {
  final out = <AiRenderNode>[];
  var i = 0;
  while (i < parts.length) {
    final part = parts[i];
    if (part is AiToolCallPart) {
      final tools = <AiToolCallPart>[];
      while (i < parts.length && parts[i] is AiToolCallPart) {
        tools.add(parts[i] as AiToolCallPart);
        i++;
      }
      if (tools.length == 1) {
        out.add(AiRenderPart(tools.single));
      } else {
        out.add(AiRenderToolGroup(tools));
      }
      continue;
    }
    if (part is AiReasoningPart) {
      final group = <AiReasoningPart>[];
      while (i < parts.length && parts[i] is AiReasoningPart) {
        group.add(parts[i] as AiReasoningPart);
        i++;
      }
      out.add(
        group.length == 1
            ? AiRenderPart(group.single)
            : AiRenderReasoningGroup(group),
      );
      continue;
    }
    out.add(AiRenderPart(part));
    i++;
  }
  return out;
}
