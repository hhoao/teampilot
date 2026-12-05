import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../chat_interaction.dart';
import '../hook_support.dart';
import '../hook_writer.dart';

/// Package-local hook sources for the legacy session-home path.
///
/// The staged launch coordinator normally writes hooks before session-home
/// materialization (`hooksAlreadyMaterialized`), and the app passes those
/// providers in through `ResourceProviderSet`. This file only covers launches
/// that skip staging: the providers below rebuild the same neutral entries
/// from package-owned capabilities (hook writer / runtime events) so the
/// package does not need the app's registry-backed provider set.
///
/// The provider shapes mirror the app's `resource/providers/` classes; keep
/// them in sync if the shared assembler contract changes.

final class FlashskyaiBusAwarenessHookProvider
    implements HookContributionProvider {
  const FlashskyaiBusAwarenessHookProvider();

  @override
  String get providerId => 'bus-awareness';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final member = context.member;
    if (member == null || !member.isValid) return const [];
    const writer = FlashskyaiHookWriter();
    if (!writer.supportsEvent(HookEvent.sessionStart)) return const [];
    final entries = const HookSeatContextCompleter().busAwarenessHooks(
      member: member,
      hook: writer,
    );
    return _contributions(providerId, ResourceOriginKind.managed, entries);
  }
}

final class FlashskyaiBusIdleHookProvider implements HookContributionProvider {
  FlashskyaiBusIdleHookProvider({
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

final class FlashskyaiRuntimeEventHookProvider
    implements HookContributionProvider {
  FlashskyaiRuntimeEventHookProvider({
    required this.endpoint,
    required this.memberId,
  });

  final MemberAgentStatusEndpoint endpoint;
  final String memberId;

  @override
  String get providerId => 'runtime-event';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final entries = const FlashskyaiChatInteraction().managedHookEntries(
      RuntimeEventHookContext(
        endpoint: endpoint,
        memberId: memberId,
        hookSupport: flashskyaiHookSupport,
      ),
    );
    return [
      for (final entry in entries)
        if (_supports(entry, context))
          _contribution(providerId, ResourceOriginKind.managed, entry),
    ];
  }
}

final class FlashskyaiExtensionHookProvider
    implements HookContributionProvider, HookContributionProviderOptional {
  FlashskyaiExtensionHookProvider({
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

final class FlashskyaiManagedHookProvider implements HookContributionProvider {
  FlashskyaiManagedHookProvider({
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
  if (!flashskyaiHookSupport.support(entry.event).supported) return false;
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
