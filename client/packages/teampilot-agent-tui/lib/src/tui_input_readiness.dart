import 'package:equatable/equatable.dart';

final class TuiInputReadiness extends Equatable {
  const TuiInputReadiness({
    this.readyNeedles = const [],
    this.bootGateNeedles = const [],
    this.readyDwell = Duration.zero,
  });

  static const bootFrameOnly = TuiInputReadiness();

  final List<String> readyNeedles;
  final List<String> bootGateNeedles;
  final Duration readyDwell;

  bool get waitsForSurface => readyNeedles.isNotEmpty;

  bool isReady(String probeWindow) =>
      !waitsForSurface || readyNeedles.any(probeWindow.contains);

  bool needsBootGateNudge(String probeWindow) =>
      bootGateNeedles.any(probeWindow.contains);

  @override
  List<Object?> get props => [readyNeedles, bootGateNeedles, readyDwell];
}

final class TuiInputSurfaceWatch {
  TuiInputSurfaceWatch({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  DateTime? _readySince;
  String? _stableWindow;

  bool observe({
    required TuiInputReadiness? readiness,
    required String probeWindow,
  }) {
    if (readiness == null) {
      _reset();
      return true;
    }
    if (!readiness.isReady(probeWindow)) {
      _reset();
      return false;
    }
    if (readiness.readyDwell <= Duration.zero) {
      _reset();
      return true;
    }
    if (_stableWindow != probeWindow) {
      _stableWindow = probeWindow;
      _readySince = _now();
      return false;
    }
    return _now().difference(_readySince!) >= readiness.readyDwell;
  }

  void _reset() {
    _readySince = null;
    _stableWindow = null;
  }
}

bool isTuiInputSurfaceReady({
  required TuiInputReadiness? readiness,
  required String probeWindow,
}) => readiness == null || readiness.isReady(probeWindow);
