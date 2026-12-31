import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/telemetry_filter.dart';
import '../models/power_models.dart';
import '../widgets/live_sparkline.dart';
import 'logs_provider.dart';
import 'settings_provider.dart';

class TelemetryState {
  static const int kUiHistoryWindow = 120;

  final TelemetryData raw;
  final TelemetryData display;
  final AdcRawData adcRaw;
  /// Recent window (up to 120 points) for sparkline rendering.
  final List<HistoryPoint> history;
  /// Full recorded count (up to 3600 points) available for CSV export.
  final int historyCount;

  const TelemetryState({
    this.raw = const TelemetryData(),
    this.display = const TelemetryData(),
    this.adcRaw = const AdcRawData(),
    this.history = const [],
    this.historyCount = 0,
  });

  TelemetryState copyWith({
    TelemetryData? raw,
    TelemetryData? display,
    AdcRawData? adcRaw,
    List<HistoryPoint>? history,
    int? historyCount,
  }) {
    return TelemetryState(
      raw: raw ?? this.raw,
      display: display ?? this.display,
      adcRaw: adcRaw ?? this.adcRaw,
      history: history ?? this.history,
      historyCount: historyCount ?? this.historyCount,
    );
  }
}

class TelemetryNotifier extends Notifier<TelemetryState> {
  final TelemetryFilter _filter = TelemetryFilter();
  final ListQueue<HistoryPoint> _history = ListQueue<HistoryPoint>();

  TelemetryData _pendingRaw = const TelemetryData();
  TelemetryData _pendingDisplay = const TelemetryData();
  AdcRawData _pendingAdc = const AdcRawData();
  bool _historyDirty = false;
  Timer? _flushTimer;

  @override
  TelemetryState build() {
    ref.listen<DisplayFilterMode>(
      settingsProvider.select((s) => s.displayFilterMode),
      (prev, next) {
        if (prev != next) {
          _filter.reset();
          if (_pendingRaw.vout != null || _pendingRaw.iout != null) {
            _pendingDisplay = _filter.apply(_pendingRaw, next);
          } else {
            _pendingDisplay = _pendingRaw;
          }
          _flushNow();
        }
      },
    );

    ref.onDispose(() {
      _flushTimer?.cancel();
      _flushTimer = null;
    });

    return const TelemetryState();
  }

  void _scheduleFlush() {
    if (_flushTimer?.isActive ?? false) return;
    _flushTimer = Timer(const Duration(milliseconds: 50), () {
      if (!ref.mounted) return;
      _flushNow();
    });
  }

  List<HistoryPoint> _buildRecentWindow() {
    final len = _history.length;
    if (len == 0) return const [];
    final skip =
        len > TelemetryState.kUiHistoryWindow ? len - TelemetryState.kUiHistoryWindow : 0;
    return _history.skip(skip).toList(growable: false);
  }

  void _flushNow() {
    state = TelemetryState(
      raw: _pendingRaw,
      display: _pendingDisplay,
      adcRaw: _pendingAdc,
      history: _historyDirty ? _buildRecentWindow() : state.history,
      historyCount: _history.length,
    );
    _historyDirty = false;
  }

  void ingestTelemetry(TelemetryData parsed) {
    final mode = ref.read(settingsProvider).displayFilterMode;
    _pendingRaw = parsed;
    _pendingDisplay = _filter.apply(parsed, mode);

    if (parsed.vout != null && parsed.iout != null && parsed.power != null) {
      final now = DateTime.now();
      _history.addLast(HistoryPoint(
        t: now.millisecondsSinceEpoch,
        ts: LogsNotifier.formatTimestamp(now),
        vout: parsed.vout!,
        iout: parsed.iout!,
        power: parsed.power!,
        ta: parsed.ta,
        tb: parsed.tb,
        fan: parsed.fan,
      ));
      while (_history.length > 3600) {
        _history.removeFirst();
      }
      _historyDirty = true;
    }

    _scheduleFlush();
  }

  /// Builds an envelope-downsampled channel series across the full buffered
  /// history (up to 3600 points) so transient spikes/valleys are preserved.
  WaveformChannelData buildTrendChannel({
    required bool isCurrent,
    int maxPoints = 180,
  }) {
    final len = _history.length;
    if (len == 0) return const WaveformChannelData();
    final src = _history.toList(growable: false);
    return downsampleHistoryChannel(
      src,
      valueOf: isCurrent ? (p) => p.iout : (p) => p.vout,
      maxPoints: maxPoints,
    );
  }

  /// Latest unthrottled 12-bit ADC frame (0 ms lag, independent of the 50 ms UI batch timer).
  AdcRawData get latestAdcRaw => _pendingAdc;

  void ingestAdcRaw(AdcRawData adc) {
    final isFirstSample =
        state.adcRaw.vout == null && state.adcRaw.dacCv == null;
    _pendingAdc = adc;
    if (isFirstSample) {
      _flushNow();
    } else {
      _scheduleFlush();
    }
  }

  void resetFilter() {
    _filter.reset();
    _pendingDisplay = _pendingRaw;
    _flushNow();
  }

  void clearHistory() {
    _history.clear();
    _historyDirty = true;
    _flushNow();
  }

  String exportHistoryCsv() =>
      ref.read(csvExportServiceProvider).buildHistoryCsv(_history);
}

final telemetryProvider = NotifierProvider<TelemetryNotifier, TelemetryState>(
  TelemetryNotifier.new,
);
