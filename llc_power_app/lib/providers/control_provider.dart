import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'settings_provider.dart';

/// App-level state for dashboard control targets and quick-control options.
/// Separates MCU-confirmed active values (`applied*`) from local editable
/// drafts (`target*`) so reconnecting never silently overwrites the device.
class ControlDraftState {
  final double targetV;
  final double targetI;
  final int fanDuty;
  final bool viAutoSend;
  final double? lastSentV;
  final double? lastSentI;
  final double? appliedV;
  final double? appliedI;
  final bool? appliedFanManual;
  final int? appliedFanDuty;
  final bool syncedFromDevice;
  final bool configDirty;
  final bool editingV;
  final bool editingI;

  const ControlDraftState({
    this.targetV = 48.0,
    this.targetI = 5.0,
    this.fanDuty = 50,
    this.viAutoSend = false,
    this.lastSentV,
    this.lastSentI,
    this.appliedV,
    this.appliedI,
    this.appliedFanManual,
    this.appliedFanDuty,
    this.syncedFromDevice = false,
    this.configDirty = false,
    this.editingV = false,
    this.editingI = false,
  });

  bool get isVDirty => appliedV != null && (targetV - appliedV!).abs() > 0.005;

  bool get isIDirty => appliedI != null && (targetI - appliedI!).abs() > 0.005;

  ControlDraftState copyWith({
    double? targetV,
    double? targetI,
    int? fanDuty,
    bool? viAutoSend,
    double? lastSentV,
    double? lastSentI,
    double? appliedV,
    bool clearAppliedV = false,
    double? appliedI,
    bool clearAppliedI = false,
    bool? appliedFanManual,
    bool clearAppliedFan = false,
    int? appliedFanDuty,
    bool? syncedFromDevice,
    bool? configDirty,
    bool? editingV,
    bool? editingI,
  }) {
    return ControlDraftState(
      targetV: targetV ?? this.targetV,
      targetI: targetI ?? this.targetI,
      fanDuty: fanDuty ?? this.fanDuty,
      viAutoSend: viAutoSend ?? this.viAutoSend,
      lastSentV: lastSentV ?? this.lastSentV,
      lastSentI: lastSentI ?? this.lastSentI,
      appliedV: clearAppliedV ? null : (appliedV ?? this.appliedV),
      appliedI: clearAppliedI ? null : (appliedI ?? this.appliedI),
      appliedFanManual:
          clearAppliedFan ? null : (appliedFanManual ?? this.appliedFanManual),
      appliedFanDuty:
          clearAppliedFan ? null : (appliedFanDuty ?? this.appliedFanDuty),
      syncedFromDevice: syncedFromDevice ?? this.syncedFromDevice,
      configDirty: configDirty ?? this.configDirty,
      editingV: editingV ?? this.editingV,
      editingI: editingI ?? this.editingI,
    );
  }
}

class ControlDraftNotifier extends Notifier<ControlDraftState> {
  @override
  ControlDraftState build() {
    if (ref.read(autoInitProvider)) {
      ref.listen(settingsProvider, (prev, next) {
        if (state.syncedFromDevice) return;
        final nextV = (!state.editingV &&
                state.lastSentV == null &&
                next.lastTargetV != null)
            ? next.lastTargetV!
            : state.targetV;
        final nextI = (!state.editingI &&
                state.lastSentI == null &&
                next.lastTargetI != null)
            ? next.lastTargetI!
            : state.targetI;
        state = state.copyWith(
          targetV: nextV,
          targetI: nextI,
          fanDuty: next.lastFanDuty,
          viAutoSend: next.viAutoSend,
        );
      });
    }
    final s = ref.read(settingsProvider);
    return ControlDraftState(
      targetV: s.lastTargetV ?? 48.0,
      targetI: s.lastTargetI ?? 5.0,
      fanDuty: s.lastFanDuty,
      viAutoSend: s.viAutoSend,
    );
  }

  void _persist({
    bool? viAutoSend,
    int? fanDuty,
    double? lastTargetV,
    double? lastTargetI,
  }) {
    if (!ref.read(autoInitProvider)) return;
    unawaited(
      ref.read(settingsProvider.notifier).saveControlDraft(
            viAutoSend: viAutoSend,
            fanDuty: fanDuty,
            lastTargetV: lastTargetV,
            lastTargetI: lastTargetI,
          ),
    );
  }

  void setTargetV(double value) {
    state = state.copyWith(targetV: value);
    _persist(lastTargetV: value);
  }

  void setTargetI(double value) {
    state = state.copyWith(targetI: value);
    _persist(lastTargetI: value);
  }

  void setFanDuty(int duty) {
    final clamped = duty.clamp(0, 100);
    state = state.copyWith(fanDuty: clamped);
    _persist(fanDuty: clamped);
  }

  void setEditing({bool? v, bool? i}) {
    state = state.copyWith(
      editingV: v ?? state.editingV,
      editingI: i ?? state.editingI,
    );
  }

  void toggleViAutoSend() {
    final next = !state.viAutoSend;
    state = state.copyWith(viAutoSend: next);
    _persist(viAutoSend: next);
  }

  void setViAutoSend(bool enabled) {
    state = state.copyWith(viAutoSend: enabled);
    _persist(viAutoSend: enabled);
  }

  /// Called after the firmware ACKs `kCmdSetViTarget` so all screens stay
  /// aligned with the latest confirmed target voltage/current.
  void markViApplied({double? vout, double? iout}) {
    if (vout == null && iout == null) return;
    state = state.copyWith(
      targetV: vout ?? state.targetV,
      targetI: iout ?? state.targetI,
      appliedV: vout ?? state.appliedV,
      appliedI: iout ?? state.appliedI,
      lastSentV: vout ?? state.lastSentV,
      lastSentI: iout ?? state.lastSentI,
      configDirty: true,
    );
    _persist(lastTargetV: vout, lastTargetI: iout);
  }

  /// Applies authoritative runtime targets queried from the MCU after connect.
  /// Active text-field edits are preserved while `applied*` still updates.
  void syncFromDevice({
    double? targetV,
    double? targetI,
    bool? fanManual,
    int? fanDuty,
    bool forceOverwriteDraft = false,
  }) {
    final updateDraftV =
        targetV != null && (forceOverwriteDraft || !state.editingV);
    final updateDraftI =
        targetI != null && (forceOverwriteDraft || !state.editingI);
    final nextFanDuty =
        (fanManual == true && fanDuty != null) ? fanDuty.clamp(0, 100) : null;

    state = state.copyWith(
      targetV: updateDraftV ? targetV : state.targetV,
      targetI: updateDraftI ? targetI : state.targetI,
      appliedV: targetV ?? state.appliedV,
      appliedI: targetI ?? state.appliedI,
      appliedFanManual: fanManual ?? state.appliedFanManual,
      appliedFanDuty: fanDuty != null ? fanDuty.clamp(0, 100) : state.appliedFanDuty,
      fanDuty: nextFanDuty ?? state.fanDuty,
      syncedFromDevice: true,
      configDirty: false,
    );
    _persist(
      lastTargetV: updateDraftV ? targetV : null,
      lastTargetI: updateDraftI ? targetI : null,
      fanDuty: nextFanDuty,
    );
  }

  void markUserCfgDirty() {
    if (!state.configDirty) {
      state = state.copyWith(configDirty: true);
    }
  }

  void markUserCfgSaved() {
    if (state.configDirty) {
      state = state.copyWith(configDirty: false);
    }
  }

  void resetSync() {
    state = state.copyWith(
      clearAppliedV: true,
      clearAppliedI: true,
      clearAppliedFan: true,
      syncedFromDevice: false,
      configDirty: false,
    );
  }
}

final controlDraftProvider =
    NotifierProvider<ControlDraftNotifier, ControlDraftState>(
  ControlDraftNotifier.new,
);
