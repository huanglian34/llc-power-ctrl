import '../models/power_models.dart';

/// Pure-Dart EMA + deadband/jump display filter for Vout/Iout telemetry.
class TelemetryFilter {
  double? _emaV;
  double? _emaI;
  double? _dispV;
  double? _dispI;
  int _lastDispMs = 0;

  void reset() {
    _emaV = null;
    _emaI = null;
    _dispV = null;
    _dispI = null;
    _lastDispMs = 0;
  }

  TelemetryData apply(TelemetryData raw, DisplayFilterMode mode) {
    if (mode == DisplayFilterMode.off) {
      return raw;
    }

    final isSteady = mode == DisplayFilterMode.steady;
    final alpha = isSteady ? 0.15 : 0.25;
    final jumpV = isSteady ? 0.80 : 0.50;
    final jumpI = isSteady ? 0.40 : 0.30;
    final deadbandV = isSteady ? 0.05 : 0.03;
    final deadbandI = isSteady ? 0.03 : 0.02;
    final holdMs = isSteady ? 450 : 300;

    final rawV = raw.vout;
    final rawI = raw.iout;
    var jumped = false;

    if (rawV != null) {
      if (_emaV == null || (rawV - _emaV!).abs() >= jumpV) {
        _emaV = rawV;
        jumped = true;
      } else {
        _emaV = _emaV! + alpha * (rawV - _emaV!);
      }
    } else {
      _emaV = null;
      _dispV = null;
    }

    if (rawI != null) {
      if (_emaI == null || (rawI - _emaI!).abs() >= jumpI) {
        _emaI = rawI;
        jumped = true;
      } else {
        _emaI = _emaI! + alpha * (rawI - _emaI!);
      }
    } else {
      _emaI = null;
      _dispI = null;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final holdElapsed = (nowMs - _lastDispMs) >= holdMs;
    if (jumped || _dispV == null || _dispI == null || holdElapsed) {
      if (_emaV != null &&
          (jumped ||
              _dispV == null ||
              (_emaV! - _dispV!).abs() >= deadbandV)) {
        _dispV = _emaV;
      }
      if (_emaI != null &&
          (jumped ||
              _dispI == null ||
              (_emaI! - _dispI!).abs() >= deadbandI)) {
        _dispI = _emaI;
      }
      _lastDispMs = nowMs;
    }

    final dispV = _dispV ?? rawV;
    final dispI = _dispI ?? rawI;
    final dispP = (dispV != null && dispI != null)
        ? double.parse((dispV * dispI).toStringAsFixed(1))
        : raw.power;

    return TelemetryData(
      vout: dispV,
      iout: dispI,
      power: dispP,
      dacCv: raw.dacCv,
      dacCc: raw.dacCc,
      ta: raw.ta,
      tb: raw.tb,
      stateCode: raw.stateCode,
      state: raw.state,
      ccMode: raw.ccMode,
      fanManual: raw.fanManual,
      fan: raw.fan,
      faults: raw.faults,
      flags: raw.flags,
    );
  }
}
