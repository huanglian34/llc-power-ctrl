import 'package:flutter_riverpod/flutter_riverpod.dart';

/// App-level state for dashboard control targets and quick-control options.
/// Persists across tab switches, mobile/desktop layout changes, and syncs
/// whenever a `setVi` command is acknowledged by the device.
class ControlDraftState {
  final double targetV;
  final double targetI;
  final int fanDuty;
  final bool viAutoSend;
  final double? lastSentV;
  final double? lastSentI;

  const ControlDraftState({
    this.targetV = 48.0,
    this.targetI = 5.0,
    this.fanDuty = 50,
    this.viAutoSend = false,
    this.lastSentV,
    this.lastSentI,
  });

  ControlDraftState copyWith({
    double? targetV,
    double? targetI,
    int? fanDuty,
    bool? viAutoSend,
    double? lastSentV,
    double? lastSentI,
  }) {
    return ControlDraftState(
      targetV: targetV ?? this.targetV,
      targetI: targetI ?? this.targetI,
      fanDuty: fanDuty ?? this.fanDuty,
      viAutoSend: viAutoSend ?? this.viAutoSend,
      lastSentV: lastSentV ?? this.lastSentV,
      lastSentI: lastSentI ?? this.lastSentI,
    );
  }
}

class ControlDraftNotifier extends Notifier<ControlDraftState> {
  @override
  ControlDraftState build() => const ControlDraftState();

  void setTargetV(double value) {
    state = state.copyWith(targetV: value);
  }

  void setTargetI(double value) {
    state = state.copyWith(targetI: value);
  }

  void setFanDuty(int duty) {
    state = state.copyWith(fanDuty: duty.clamp(0, 100));
  }

  void toggleViAutoSend() {
    state = state.copyWith(viAutoSend: !state.viAutoSend);
  }

  void setViAutoSend(bool enabled) {
    state = state.copyWith(viAutoSend: enabled);
  }

  /// Called after the firmware ACKs `kCmdSetViTarget` so all screens stay
  /// aligned with the latest confirmed target voltage/current.
  void markViApplied({double? vout, double? iout}) {
    if (vout == null && iout == null) return;
    state = state.copyWith(
      targetV: vout ?? state.targetV,
      targetI: iout ?? state.targetI,
      lastSentV: vout ?? state.lastSentV,
      lastSentI: iout ?? state.lastSentI,
    );
  }
}

final controlDraftProvider =
    NotifierProvider<ControlDraftNotifier, ControlDraftState>(
  ControlDraftNotifier.new,
);
