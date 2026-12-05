import 'package:equatable/equatable.dart';

import 'tui_ack_timing.dart';
import 'tui_input_readiness.dart';

enum TuiCrAckStrategy { anchorCellClears, composerMovesDown, timed }

final class TuiCrAckConfig extends Equatable {
  const TuiCrAckConfig({
    this.strategy = TuiCrAckStrategy.anchorCellClears,
    this.hookSubmitAck = false,
    this.pasteBaseline = false,
    this.pasteZoneBottomPad = 0,
  });

  const TuiCrAckConfig.productionDefault()
    : strategy = TuiCrAckStrategy.anchorCellClears,
      hookSubmitAck = false,
      pasteBaseline = false,
      pasteZoneBottomPad = 0;

  final TuiCrAckStrategy strategy;
  final bool hookSubmitAck;
  final bool pasteBaseline;
  final int pasteZoneBottomPad;

  @override
  List<Object?> get props => [
    strategy,
    hookSubmitAck,
    pasteBaseline,
    pasteZoneBottomPad,
  ];
}

final class TuiInterruptPlan extends Equatable {
  const TuiInterruptPlan({
    required this.steps,
    this.gapBetweenSteps = Duration.zero,
  });

  final List<String> steps;
  final Duration gapBetweenSteps;

  @override
  List<Object?> get props => [steps, gapBetweenSteps];
}

final class TuiProtocolConfig extends Equatable {
  const TuiProtocolConfig({
    this.crAckConfig = const TuiCrAckConfig(),
    this.readiness = TuiInputReadiness.bootFrameOnly,
    this.timing = TuiAutomationTiming.productionTiming,
    this.pasteSettle = Duration.zero,
    this.interruptPlan = const TuiInterruptPlan(steps: ['\x03']),
    this.dismissMentionPopup = false,
    this.bootQuietAfter = const Duration(milliseconds: 500),
    this.bootMaxWait = const Duration(seconds: 8),
    this.idleAfter = const Duration(milliseconds: 2500),
    this.readinessPollInterval = const Duration(milliseconds: 100),
    this.bootGateNudgeGap = const Duration(milliseconds: 600),
  });

  final TuiCrAckConfig crAckConfig;
  final TuiInputReadiness readiness;
  final TuiAutomationTiming timing;
  final Duration pasteSettle;
  final TuiInterruptPlan interruptPlan;
  final bool dismissMentionPopup;
  final Duration bootQuietAfter;
  final Duration bootMaxWait;
  final Duration idleAfter;
  final Duration readinessPollInterval;
  final Duration bootGateNudgeGap;

  @override
  List<Object?> get props => [
    crAckConfig,
    readiness,
    timing,
    pasteSettle,
    interruptPlan,
    dismissMentionPopup,
    bootQuietAfter,
    bootMaxWait,
    idleAfter,
    readinessPollInterval,
    bootGateNudgeGap,
  ];
}
