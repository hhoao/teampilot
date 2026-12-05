/// One enabled extension's `settings-hook` effect, materialized for render.
class ExtensionSettingsHook {
  const ExtensionSettingsHook({
    required this.extensionId,
    required this.event,
    required this.matcher,
    required this.command,
  });

  final String extensionId;
  final String event;
  final String matcher;
  final String command;
}
