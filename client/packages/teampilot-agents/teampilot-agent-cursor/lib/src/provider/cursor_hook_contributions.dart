import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../chat_interaction.dart';
import '../hook_support.dart';
import '../hook_writer.dart';

/// Package-local hook sources for the legacy session-home path.
final class CursorBusAwarenessHookProvider
    implements HookContributionProvider {
  const CursorBusAwarenessHookProvider();

  @override
  String get providerId => 'bus-awareness';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final member = context.member;
    if (member == null || !member.isValid) return const [];
    const writer = CursorHookWriter();
    if (!writer.supportsEvent(HookEvent.sessionStart)) return const [];
    final entries = const HookSeatContextCompleter().busAwarenessHooks(
      member: member,
      hook: writer,
    );
    return _contributions(providerId, ResourceOriginKind.managed, entries);
  }
}

final class CursorBusIdleHookProvider implements HookContributionProvider {
  CursorBusIdleHookProvider({
    required MemberBusIdleEndpoint endpoint,
    required String memberId,
  }) : _entries = const HookSeatContextCompleter().busIdleHooks(
         idle: endpoint,
         memberId: memberId,
       );

  final List<HookEntry> _entries;

  @override
  String get providerId => 'bus-idle';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) => [
    for (final entry in _entries)
      if (_supports(entry, context))
        _contribution(providerId, ResourceOriginKind.managed, entry),
  ];
}

final class CursorRuntimeEventHookProvider
    implements HookContributionProvider {
  CursorRuntimeEventHookProvider({
    required this.endpoint,
    required this.memberId,
  });

  final MemberAgentStatusEndpoint endpoint;
  final String memberId;

  @override
  String get providerId => 'runtime-event';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final entries = const CursorChatInteraction().managedHookEntries(
      RuntimeEventHookContext(
        endpoint: endpoint,
        memberId: memberId,
        hookSupport: cursorHookSupport,
      ),
    );
    return [
      for (final entry in entries)
        if (_supports(entry, context))
          _contribution(providerId, ResourceOriginKind.managed, entry),
    ];
  }
}

/// Hook sources injected at the launch boundary (mirrors the app helper).
List<HookContributionProvider> cursorSessionHomeHookProviders(
  SessionHomeContext ctx,
) {
  if (ctx.resourceProviders.hooks.isNotEmpty) {
    return List.unmodifiable(ctx.resourceProviders.hooks);
  }
  if (ctx.hookLibraryProvider != null) return [ctx.hookLibraryProvider!];
  if (ctx.hooks.isNotEmpty) {
    return [UserHookContributionProvider(entries: ctx.hooks)];
  }
  return const [];
}

bool _supports(HookEntry entry, HookProviderContext context) {
  if (!cursorHookSupport.support(entry.event).supported) return false;
  return entry.action is! HttpHookAction || context.supportsHttp;
}

Iterable<HookContribution> _contributions(
  String providerId,
  ResourceOriginKind kind,
  Iterable<HookEntry> entries,
) => [for (final entry in entries) _contribution(providerId, kind, entry)];

HookContribution _contribution(
  String providerId,
  ResourceOriginKind kind,
  HookEntry entry,
) => HookContribution(
  sourceId: entry.id,
  entry: entry,
  origin: ContributionOrigin(
    providerId: providerId,
    kind: kind,
    sourceId: entry.id,
  ),
);
