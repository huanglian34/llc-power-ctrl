import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/protocol.dart';
import '../models/power_models.dart';
import 'connection_provider.dart';
import 'logs_provider.dart';
import 'params_provider.dart';
import 'session_provider.dart';
import 'telemetry_provider.dart';

class SweepNotifier extends Notifier<SweepState> {
  bool _cancelled = false;

  @override
  SweepState build() {
    ref.listen<bool>(
      connectionProvider.select((c) => c.status.connected),
      (prev, connected) {
        if (!connected && state.running) {
          _cancelled = true;
        }
      },
    );
    ref.onDispose(() {
      _cancelled = true;
    });
    return const SweepState();
  }

  void _log(String msg, [LogLevel level = LogLevel.info]) {
    ref.read(logsProvider.notifier).addLog(msg, level);
  }

  Future<void> startSweep(SweepConfig cfg) async {
    final connected = ref.read(connectionProvider).status.connected;
    final telemetry = ref.read(telemetryProvider).raw;

    if (!connected) {
      throw Exception('请先连接设备');
    }
    if (!telemetry.isStandby) {
      throw Exception('请在 STANDBY 待机态（关闭主输出）下执行自动扫点测试');
    }
    if (state.running) {
      throw Exception('自动扫点测试正在运行中');
    }

    final chNorm = cfg.channel.toLowerCase();
    if (chNorm != 'cv' && chNorm != 'cc' && chNorm != 'both') {
      throw Exception('通道必须为 cv、cc 或 both');
    }
    if (cfg.startV < 0.0 || cfg.stopV > 2.5 || cfg.stopV <= cfg.startV) {
      throw Exception('电压范围非法，需满足 0.0 <= 起始 < 终止 <= 2.5 V');
    }
    if (cfg.stepV < 0.01 || cfg.stepV > 1.0) {
      throw Exception('步进需在 0.01 ~ 1.00 V 之间');
    }

    final settleMs = cfg.settleMs.clamp(60, 3000);
    final samplesPerPoint = cfg.samplesPerPoint.clamp(1, 10);
    final thresholdMv = cfg.thresholdMv.clamp(0.5, 100.0);

    final voltages = <double>[];
    var v = cfg.startV;
    while (v <= cfg.stopV + 1e-6 && voltages.length < 251) {
      voltages.add(double.parse(math.min(2.5, v).toStringAsFixed(4)));
      v += cfg.stepV;
    }
    if (voltages.isEmpty || (voltages.last - cfg.stopV).abs() > 1e-4) {
      if (voltages.length < 251) {
        voltages.add(double.parse(cfg.stopV.toStringAsFixed(4)));
      }
    }

    final channels = chNorm == 'both' ? ['cv', 'cc'] : [chNorm];
    final plan = <(String, double)>[
      for (final c in channels)
        for (final vv in voltages) (c, vv),
    ];

    final normCfg = SweepConfig(
      channel: chNorm,
      startV: double.parse(cfg.startV.toStringAsFixed(4)),
      stopV: double.parse(cfg.stopV.toStringAsFixed(4)),
      stepV: double.parse(cfg.stepV.toStringAsFixed(4)),
      settleMs: settleMs,
      samplesPerPoint: samplesPerPoint,
      thresholdMv: thresholdMv,
    );

    _cancelled = false;
    state = SweepState(
      running: true,
      config: normCfg,
      progress: 0,
      total: plan.length,
      currentChannel: channels.first,
      currentSetV: voltages.first,
      results: const [],
      summary: null,
      error: null,
    );

    _log(
      '开始 DAC-ADC 自动扫点测试: 通道=${chNorm.toUpperCase()}, '
      '${normCfg.startV.toStringAsFixed(2)}~${normCfg.stopV.toStringAsFixed(2)}V '
      '(步进 ${normCfg.stepV.toStringAsFixed(2)}V, 共 ${plan.length} 点, 稳定 ${settleMs}ms)',
      LogLevel.info,
    );

    unawaited(_runSweepTask(plan, normCfg));
  }

  void stopSweep() {
    _cancelled = true;
  }

  Future<bool> _sleepCancelable(int ms) async {
    final end = DateTime.now().add(Duration(milliseconds: ms));
    while (DateTime.now().isBefore(end)) {
      if (_cancelled || !ref.read(connectionProvider).status.connected) {
        return false;
      }
      final remaining = end.difference(DateTime.now()).inMilliseconds;
      await Future.delayed(
        Duration(milliseconds: remaining.clamp(5, 50).toInt()),
      );
    }
    return !_cancelled && ref.read(connectionProvider).status.connected;
  }

  Future<void> _runSweepTask(
    List<(String, double)> plan,
    SweepConfig cfg,
  ) async {
    final session = ref.read(powerSessionProvider);
    final origTelemetry = ref.read(telemetryProvider).raw;
    final origCv = origTelemetry.dacCv;
    final origCc = origTelemetry.dacCc;
    final results = <SweepPoint>[];
    String? errMsg;

    try {
      try {
        await session.paramGet(kParamVddaMv);
        await Future.delayed(const Duration(milliseconds: 60));
      } catch (_) {}

      for (var idx = 0; idx < plan.length; idx++) {
        final (ch, setV) = plan[idx];
        if (_cancelled) {
          errMsg = '测试已手动中止';
          break;
        }
        if (!ref.read(connectionProvider).status.connected) {
          errMsg = '连接已断开，测试中止';
          break;
        }
        if (!ref.read(telemetryProvider).raw.isStandby) {
          errMsg = '检测到设备退出 STANDBY 待机态，测试自动中止';
          break;
        }

        state = state.copyWith(
          currentChannel: ch,
          currentSetV: setV,
        );

        if (ch == 'cv') {
          await session.setDac(cv: setV);
        } else {
          await session.setDac(cc: setV);
        }

        final isFirstOfCh = idx == 0 || plan[idx - 1].$1 != ch;
        final waitMs =
            cfg.settleMs + (isFirstOfCh ? math.min<int>(400, cfg.settleMs) : 0);
        if (!await _sleepCancelable(waitMs)) {
          errMsg = '测试已中止';
          break;
        }

        final rawList = <int>[];
        for (var s = 0; s < cfg.samplesPerPoint; s++) {
          if (_cancelled || !ref.read(connectionProvider).status.connected) {
            break;
          }
          await session.waitNextAdcRaw();
          final val = ref.read(telemetryProvider).adcRaw.byChannel(ch);
          if (val != null) rawList.add(val);
          await Future.delayed(const Duration(milliseconds: 25));
        }

        if (rawList.isEmpty) {
          errMsg = '点 ${setV.toStringAsFixed(3)}V 未收到 ADC 回采帧';
          break;
        }

        final avgRaw = rawList.reduce((a, b) => a + b) / rawList.length;
        final vdda = ref.read(paramsProvider)[kParamVddaMv] ?? 3300;
        final measMv =
            double.parse(((avgRaw * vdda) / 4095.0).toStringAsFixed(2));
        final setMv = double.parse((setV * 1000.0).toStringAsFixed(2));
        final errMv = double.parse((measMv - setMv).toStringAsFixed(2));
        final passed = errMv.abs() <= cfg.thresholdMv;

        results.add(SweepPoint(
          idx: idx + 1,
          channel: ch,
          setV: setV,
          setMv: setMv,
          adcRaw: double.parse(avgRaw.toStringAsFixed(1)),
          measMv: measMv,
          errMv: errMv,
          passed: passed,
        ));

        state = state.copyWith(
          results: List<SweepPoint>.unmodifiable(results),
          progress: idx + 1,
          summary: computeSweepSummary(results, cfg.thresholdMv),
        );
      }
    } catch (e) {
      errMsg = e.toString();
      _log('自动扫点测试异常: $errMsg', LogLevel.err);
    } finally {
      if (ref.mounted) {
        if (ref.read(connectionProvider).status.connected &&
            ref.read(telemetryProvider).raw.isStandby) {
          try {
            if (origCv != null || origCc != null) {
              await session.setDac(cv: origCv, cc: origCc);
            }
          } catch (_) {}
        }

        final summary = computeSweepSummary(results, cfg.thresholdMv);
        state = state.copyWith(
          running: false,
          results: List<SweepPoint>.unmodifiable(results),
          summary: summary,
          error: errMsg,
          clearError: errMsg == null,
        );

        if (errMsg != null) {
          _log('自动扫点结束 ($errMsg)', LogLevel.warn);
        } else if (summary != null) {
          final verdict = summary.passed ? 'PASS' : 'FAIL';
          _log(
            '自动扫点完成 [$verdict]: ${summary.passCount}/${summary.count} 通过, '
            '最大偏差 ${summary.maxErrMv >= 0 ? '+' : ''}${summary.maxErrMv.toStringAsFixed(2)}mV '
            '@ ${summary.maxErrAtV.toStringAsFixed(2)}V, '
            'RMSE=${summary.rmseMv.toStringAsFixed(2)}mV',
            summary.passed ? LogLevel.ok : LogLevel.warn,
          );
        }
      }
    }
  }

  String exportSweepCsv() =>
      ref.read(csvExportServiceProvider).buildSweepCsv(state.results);
}

final sweepProvider = NotifierProvider<SweepNotifier, SweepState>(
  SweepNotifier.new,
);
