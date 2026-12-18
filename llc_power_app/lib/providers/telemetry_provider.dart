import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/telemetry_filter.dart';
import '../models/power_models.dart';
import 'logs_provider.dart';
import 'settings_provider.dart';

class TelemetryState {
  final TelemetryData raw;
  final TelemetryData display;
  final AdcRawData adcRaw;
  final List<HistoryPoint> history;

  const TelemetryState({
    this.raw = const TelemetryData(),
    this.display = const TelemetryData(),
    this.adcRaw = const AdcRawData(),
    this.history = const [],
  });

  TelemetryState copyWith({
    TelemetryData? raw,
    TelemetryData? display,
    AdcRawData? adcRaw,
    List<HistoryPoint>? history,
  }) {
    return TelemetryState(
      raw: raw ?? this.raw,
      display: display ?? this.display,
      adcRaw: adcRaw ?? this.adcRaw,
      history: history ?? this.history,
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

  void _flushNow() {
    state = TelemetryState(
      raw: _pendingRaw,
      display: _pendingDisplay,
      adcRaw: _pendingAdc,
      history: _historyDirty ? _history.toList(growable: false) : state.history,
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

  void ingestAdcRaw(AdcRawData adc) {
    _pendingAdc = adc;
    _scheduleFlush();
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
