import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../cubits/session/acp/acp_chat_runtime_cubit.dart';
import '../../services/acp/acp_client_extensions.dart';
import '../../services/acp/acp_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// The six ACP bits the compose section renders.
///
/// Keeping them in one value object lets an inherited scope notify compose
/// without rebuilding the whole chat subtree on every streaming token.
@immutable
final class AcpRuntimeUiState {
  const AcpRuntimeUiState({
    required this.pendingClient,
    required this.inTurn,
    required this.modelState,
    required this.modeState,
    required this.configOptions,
    required this.availableCommands,
  });

  final AcpPendingClientRequest? pendingClient;
  final bool inTurn;
  final AcpModelState? modelState;
  final AcpModeState? modeState;
  final List<AcpConfigOption> configOptions;
  final List<NativeCommand> availableCommands;

  static AcpRuntimeUiState of(AcpChatRuntimeState state) => AcpRuntimeUiState(
    pendingClient: state.pendingClient,
    inTurn: state.inTurn,
    modelState: state.modelState,
    modeState: state.modeState,
    configOptions: state.configOptions,
    availableCommands: state.availableCommands,
  );

  @override
  bool operator ==(Object other) =>
      other is AcpRuntimeUiState &&
      other.pendingClient == pendingClient &&
      other.inTurn == inTurn &&
      other.modelState == modelState &&
      other.modeState == modeState &&
      _sameOptions(other.configOptions, configOptions) &&
      other.availableCommands == availableCommands;

  @override
  int get hashCode => Object.hash(
    pendingClient,
    inTurn,
    modelState,
    modeState,
    Object.hashAll(configOptions),
    availableCommands,
  );

  static bool _sameOptions(List<AcpConfigOption> a, List<AcpConfigOption> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Always-present ACP runtime scope.
///
/// The provider was previously a `BlocProvider` that swapped between a bare
/// child and a fake idle cubit. The fake cubit violated LSP/ISP and existed
/// only to keep the widget type stable. This scope keeps the same type while
/// exposing a nullable runtime and a small UI-state snapshot.
class AcpRuntimeScope extends StatefulWidget {
  const AcpRuntimeScope({
    required this.runtime,
    required this.child,
    super.key,
  });

  final AcpChatRuntimeCubit? runtime;
  final Widget child;

  static AcpRuntimeUiState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AcpRuntimeUiScope>()?.value;

  @override
  State<AcpRuntimeScope> createState() => _AcpRuntimeScopeState();
}

class _AcpRuntimeScopeState extends State<AcpRuntimeScope> {
  StreamSubscription<AcpChatRuntimeState>? _sub;
  AcpRuntimeUiState? _ui;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(covariant AcpRuntimeScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.runtime, widget.runtime)) _bind();
  }

  void _bind() {
    unawaited(_sub?.cancel());
    _sub = null;
    final runtime = widget.runtime;
    _ui = runtime == null ? null : AcpRuntimeUiState.of(runtime.state);
    if (runtime == null) return;
    _sub = runtime.stream.listen((state) {
      final next = AcpRuntimeUiState.of(state);
      if (!mounted || next == _ui) return;
      setState(() => _ui = next);
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _AcpRuntimeUiScope(value: _ui, child: widget.child);
}

class _AcpRuntimeUiScope extends InheritedWidget {
  const _AcpRuntimeUiScope({required this.value, required super.child});

  final AcpRuntimeUiState? value;

  @override
  bool updateShouldNotify(_AcpRuntimeUiScope oldWidget) =>
      oldWidget.value != value;
}
