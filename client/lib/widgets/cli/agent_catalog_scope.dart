import 'package:flutter/widgets.dart';

import '../../services/cli/agent_capability_catalog.dart';

/// Widget-tree override for the capability catalog.
final class AgentCatalogScope extends InheritedWidget {
  const AgentCatalogScope({
    super.key,
    required this.registry,
    required super.child,
  });

  final AgentCapabilityCatalog registry;

  static AgentCapabilityCatalog of(BuildContext context) {
    final registry = maybeOf(context);
    if (registry == null) {
      throw FlutterError('No AgentCatalogScope found above $context.');
    }
    return registry;
  }

  static AgentCapabilityCatalog? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AgentCatalogScope>()?.registry;

  /// Non-listening read for life-cycles that cannot subscribe (provider
  /// `create` callbacks, `initState`).
  static AgentCapabilityCatalog? read(BuildContext context) =>
      (context
                  .getElementForInheritedWidgetOfExactType<AgentCatalogScope>()
                  ?.widget
              as AgentCatalogScope?)
          ?.registry;

  @override
  bool updateShouldNotify(AgentCatalogScope oldWidget) =>
      oldWidget.registry != registry;
}
