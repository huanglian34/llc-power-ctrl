import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/protocol.dart';
import '../data/repositories/csv_export_service.dart';
import '../models/power_models.dart';

final csvExportServiceProvider = Provider<CsvExportService>(
  (ref) => CsvExportService(),
);

class LogsState {
  final List<LogEntry> logs;
  final List<RawLogEntry> rawLogs;
  final CommStats stats;

  const LogsState({
    this.logs = const [],
    this.rawLogs = const [],
    this.stats = const CommStats(),
  });

  LogsState copyWith({
    List<LogEntry>? logs,
    List<RawLogEntry>? rawLogs,
    CommStats? stats,
  }) {
    return LogsState(
      logs: logs ?? this.logs,
      rawLogs: rawLogs ?? this.rawLogs,
      stats: stats ?? this.stats,
    );
  }
}

class LogsNotifier extends Notifier<LogsState> {
  final ListQueue<LogEntry> _logs = ListQueue<LogEntry>();
  final ListQueue<RawLogEntry> _rawLogs = ListQueue<RawLogEntry>();
  CommStats _stats = const CommStats();
  bool _logsDirty = false;
  bool _rawDirty = false;
  Timer? _flushTimer;

  @override
  LogsState build() {
    ref.onDispose(() {
      _flushTimer?.cancel();
      _flushTimer = null;
    });
    return const LogsState();
  }

  static String formatTimestamp([DateTime? dt]) {
    final now = dt ?? DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    return '$hh:$mm:$ss.$ms';
  }

  void _scheduleFlush() {
    if (_flushTimer?.isActive ?? false) return;
    _flushTimer = Timer(const Duration(milliseconds: 50), () {
      if (!ref.mounted) return;
      _flushNow();
    });
  }

  void _flushNow() {
    state = LogsState(
      logs: _logsDirty ? _logs.toList(growable: false) : state.logs,
      rawLogs: _rawDirty ? _rawLogs.toList(growable: false) : state.rawLogs,
      stats: _stats,
    );
    _logsDirty = false;
    _rawDirty = false;
  }

  void addLog(String msg, [LogLevel level = LogLevel.info]) {
    _logs.addLast(LogEntry(ts: formatTimestamp(), msg: msg, level: level));
    while (_logs.length > 400) {
      _logs.removeFirst();
    }
    _logsDirty = true;
    _scheduleFlush();
  }

  void addRawLog(String dir, List<int> raw) {
    _rawLogs.addLast(RawLogEntry(
      ts: formatTimestamp(),
      dir: dir,
      len: raw.length,
      hex: toHex(raw),
      ascii: bytesToAscii(raw),
    ));
    while (_rawLogs.length > 400) {
      _rawLogs.removeFirst();
    }
    _rawDirty = true;
    _scheduleFlush();
  }

  void updateStats(CommStats stats) {
    _stats = stats;
    _scheduleFlush();
  }

  void clear(String target) {
    if (target == 'raw') {
      _rawLogs.clear();
      _rawDirty = true;
    } else {
      _logs.clear();
      _logsDirty = true;
    }
    _flushNow();
  }
}

final logsProvider = NotifierProvider<LogsNotifier, LogsState>(
  LogsNotifier.new,
);
