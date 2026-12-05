import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../chat_interaction.dart';
import '../hook_support.dart';

/// Package-local hook sources for the legacy session-home path.
///
/// The staged launch coordinator normally writes hooks before session-home
/// materialization (`hooksAlreadyMaterialized`), and the app passes those
/// providers in through `ResourceProviderSet`. This file only covers launches
/// that skip staging: it rebuilds the same neutral entries from package-owned
/// capabilities (hook writer / runtime events) so the package does not need
/// the app's registry-backed provider set.
final class ClaudeBusAwarenessHookProvider
    implements HookContributionProvider {
  const ClaudeBusAwarenessHookProvider();

  @override
  String get providerId => 'bus-awareness';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final member = context.member;
    if (member == null || !member.isValid) return const [];
    const writer = ClaudeFamilyHookWriter(hookSupport: claudeHookSupport);
    if (!writer.supportsEvent(HookEvent.sessionStart)) return const [];
    final entries = const HookSeatContextCompleter().busAwarenessHooks(
      member: member,
      hook: writer,
    );
    return _contributions(providerId, ResourceOriginKind.managed, entries);
  }
}

final class ClaudeBusIdleHookProvider implements HookContributionProvider {
  ClaudeBusIdleHookProvider({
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

final class ClaudeRuntimeEventHookProvider
    implements HookContributionProvider {
  ClaudeRuntimeEventHookProvider({
    required this.endpoint,
    required this.memberId,
  });

  final MemberAgentStatusEndpoint endpoint;
  final String memberId;

  @override
  String get providerId => 'runtime-event';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final entries = const ClaudeChatInteraction().managedHookEntries(
      RuntimeEventHookContext(
        endpoint: endpoint,
        memberId: memberId,
        hookSupport: claudeHookSupport,
      ),
    );
    return [
      for (final entry in entries)
        if (_supports(entry, context))
          _contribution(providerId, ResourceOriginKind.managed, entry),
    ];
  }
}

final class ClaudeExtensionHookProvider
    implements HookContributionProvider, HookContributionProviderOptional {
  ClaudeExtensionHookProvider({
    Iterable<HookEntry> entries = const [],
    Iterable<ExtensionSettingsHook> settingsHooks = const [],
    this.providerId = 'extension',
  }) : entries = List.unmodifiable([
         ...entries,
         for (final hook in settingsHooks)
           ...const HookSeatContextCompleter().extensionHooks(
             extensionId: hook.extensionId,
             events: [hook.event],
             command: hook.command,
             matcher: hook.matcher,
           ),
       ]);

  final List<HookEntry> entries;

  @override
  final String providerId;

  @override
  bool get optional => true;

  @override
  Iterable<HookContribution> provide(HookProviderContext context) =>
      _contributions(providerId, ResourceOriginKind.extension, entries);
}

final class ClaudeManagedHookProvider implements HookContributionProvider {
  ClaudeManagedHookProvider({
    required Iterable<HookEntry> entries,
    this.providerId = 'managed',
  }) : entries = List.unmodifiable(entries);

  final List<HookEntry> entries;

  @override
  final String providerId;

  @override
  Iterable<HookContribution> provide(HookProviderContext context) =>
      _contributions(providerId, ResourceOriginKind.managed, entries);
}

bool _supports(HookEntry entry, HookProviderContext context) {
  if (!claudeHookSupport.support(entry.event).supported) return false;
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
