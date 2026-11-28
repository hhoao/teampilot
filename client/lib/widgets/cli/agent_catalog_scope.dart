import 'package:flutter/widgets.dart';

import '../../services/cli/agent_capability_catalog.dart';
import '../../services/host/agent_catalog.dart';

/// Widget-tree override for the capability catalog.
final class AgentCatalogScope extends InheritedWidget {
  const AgentCatalogScope({
    super.key,
    required this.registry,
    required super.child,
  });

  final AgentCapabilityCatalog registry;

  static AgentCapabilityCatalog of(BuildContext context) =>
      maybeOf(context) ?? AgentCatalog.instance;

  static AgentCapabilityCatalog? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AgentCatalogScope>()?.registry;

  @override
  bool updateShouldNotify(AgentCatalogScope oldWidget) =>
      oldWidget.registry != registry;
}
