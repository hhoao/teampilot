/// 归一化 hook 事件（claude 命名为规范；各 CLI 由 agent 包提供的 HookSupportCapability 映射）。
enum HookEvent {
  sessionStart,
  sessionEnd,
  userPromptSubmit,
  preToolUse,
  postToolUse,
  postToolUseFailure,
  permissionRequest,
  stop,
  stopFailure,
  subagentStart,
  subagentStop,
  preCompact,
  notification,
  shellCommandRequest;

  /// 可携带静态决策（policy）的事件。
  bool get isIntercepting => switch (this) {
    HookEvent.preToolUse ||
    HookEvent.permissionRequest ||
    HookEvent.shellCommandRequest => true,
    _ => false,
  };

  static HookEvent? tryParse(String? name) {
    if (name == null || name.isEmpty) return null;
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }
}

/// 某 CLI 对某归一化事件的支持情况。
class HookCliSupport {
  const HookCliSupport({
    required this.supported,
    this.approximate = false,
    this.nativeEvent,
  });

  final bool supported;

  /// 近似语义（如 opencode `session.idle` ≈ stop）——UI 矩阵标注。
  final bool approximate;
  final String? nativeEvent;
}
