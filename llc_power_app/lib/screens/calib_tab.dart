import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/motion_widgets.dart';
import '../widgets/sweep_test_panel.dart';
import '../widgets/vout_lut_calib_panel.dart';

class _ChannelDraft {
  final TextEditingController setLow = TextEditingController(text: '0.2500');
  final TextEditingController measLow = TextEditingController();
  final TextEditingController setHigh = TextEditingController(text: '2.2500');
  final TextEditingController measHigh = TextEditingController();
  String? activePoint; // 'low' | 'high' | null
  bool rawResetDone = false;

  void reset() {
    setLow.text = '0.2500';
    measLow.clear();
    setHigh.text = '2.2500';
    measHigh.clear();
    activePoint = null;
    rawResetDone = false;
  }

  void dispose() {
    setLow.dispose();
    measLow.dispose();
    setHigh.dispose();
    measHigh.dispose();
  }
}

class _CalibParamRow {
  final int id;
  final String label;
  final String unit;
  final int def;
  final int min;
  final int max;

  const _CalibParamRow(
      this.id, this.label, this.unit, this.def, this.min, this.max);
}

const List<_CalibParamRow> _kCalibRows = [
  _CalibParamRow(kParamIsenseMvPerA, '电流灵敏度', 'mV/A', 100, 20, 500),
  _CalibParamRow(kParamDacCvGain, 'DAC_CV 增益', 'x10000', 10000, 8500, 11500),
  _CalibParamRow(kParamDacCvOffset, 'DAC_CV 零偏', '0.1mV', 0, -2000, 2000),
  _CalibParamRow(kParamDacCcGain, 'DAC_CC 增益', 'x10000', 10000, 8500, 11500),
  _CalibParamRow(kParamDacCcOffset, 'DAC_CC 零偏', '0.1mV', 0, -2000, 2000),
];

const List<double> _kVerifyPoints = [0.25, 0.5, 1.0, 1.25, 1.5, 2.0, 2.25];

class _TwoPointCalc {
  final double hwErrPct;
  final double hwOffsetMv;
  final int gainX10000;
  final int offset01Mv;
  final bool valid;

  const _TwoPointCalc({
    required this.hwErrPct,
    required this.hwOffsetMv,
    required this.gainX10000,
    required this.offset01Mv,
    required this.valid,
  });
}

class CalibTab extends ConsumerStatefulWidget {
  final bool isActive;

  const CalibTab({super.key, this.isActive = true});

  @override
  ConsumerState<CalibTab> createState() => _CalibTabState();
}

class _CalibTabState extends ConsumerState<CalibTab> {
  String _subTab = 'vout_lut'; // vout_lut | calib | sweep
  String _ch = 'cv'; // cv | cc
  final Map<String, _ChannelDraft> _drafts = {
    'cv': _ChannelDraft(),
    'cc': _ChannelDraft(),
  };

  bool _busy = false;
  final _isenseCtrl = TextEditingController(text: '100');
  final Map<int, TextEditingController> _manualCtrls = {
    for (final r in _kCalibRows) r.id: TextEditingController(text: '${r.def}'),
  };

  double _verifyNum = 1.25;
  final _verifyCtrl = TextEditingController(text: '1.2500');
  double? _verifyTarget;
  final _verifyMeasCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.read(connectionProvider).status.connected) {
        _refreshAllParams(silent: true);
      }
    });
  }

  @override
  void dispose() {
    for (final d in _drafts.values) {
      d.dispose();
    }
    _isenseCtrl.dispose();
    for (final c in _manualCtrls.values) {
      c.dispose();
    }
    _verifyCtrl.dispose();
    _verifyMeasCtrl.dispose();
    super.dispose();
  }

  _ChannelDraft get _cur => _drafts[_ch]!;

  _TwoPointCalc? _computeTwoPoint() {
    final s1 = double.tryParse(_cur.setLow.text);
    final m1 = double.tryParse(_cur.measLow.text);
    final s2 = double.tryParse(_cur.setHigh.text);
    final m2 = double.tryParse(_cur.measHigh.text);
    if (s1 == null ||
        m1 == null ||
        s2 == null ||
        m2 == null ||
        s1 < 0 ||
        s2 > 2.5 ||
        s2 - s1 < 0.2 ||
        m2 - m1 < 0.2) {
      return null;
    }

    final set1 = s1 * 10000;
    final set2 = s2 * 10000;
    final meas1 = m1 * 10000;
    final meas2 = m2 * 10000;

    final hwSlope = (meas2 - meas1) / (set2 - set1);
    final hwErrPct = (hwSlope - 1) * 100;
    final hwOffsetMv = (meas1 - hwSlope * set1) / 10;

    final gainX10000 = (((set2 - set1) / (meas2 - meas1)) * 10000).round();
    final offset01Mv = (set1 - (gainX10000 / 10000.0) * meas1).round();
    final valid = gainX10000 >= 8500 &&
        gainX10000 <= 11500 &&
        offset01Mv >= -2000 &&
        offset01Mv <= 2000;

    return _TwoPointCalc(
      hwErrPct: hwErrPct,
      hwOffsetMv: hwOffsetMv,
      gainX10000: gainX10000,
      offset01Mv: offset01Mv,
      valid: valid,
    );
  }

  Future<void> _refreshAllParams({bool silent = false}) async {
    if (!ref.read(connectionProvider).status.connected) return;
    final session = ref.read(powerSessionProvider);
    setState(() => _busy = true);
    try {
      await session.paramGet(kParamVddaMv);
      await Future.delayed(const Duration(milliseconds: 45));
      for (final row in _kCalibRows) {
        await session.paramGet(row.id);
        await Future.delayed(const Duration(milliseconds: 45));
      }
      await session.sysAction(kSysActGetInfo);
      await Future.delayed(const Duration(milliseconds: 80));
      if (mounted) {
        final pv = ref.read(paramsProvider);
        _isenseCtrl.text = '${pv[kParamIsenseMvPerA] ?? 100}';
        for (final row in _kCalibRows) {
          _manualCtrls[row.id]!.text = '${pv[row.id] ?? row.def}';
        }
        if (!silent) showAppToast(context, '已从下位机同步全部校准参数');
      }
    } catch (e) {
      if (mounted && !silent) {
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _outputRawPoint(String which) async {
    if (!ref.read(connectionProvider).status.connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    if (!ref.read(telemetryProvider).raw.isStandby) {
      showAppToast(context, '请先点击「关闭输出 OFF」进入待机态再校准', isError: true);
      return;
    }
    final v =
        double.tryParse(which == 'low' ? _cur.setLow.text : _cur.setHigh.text);
    if (v == null || v < 0 || v > 2.5) {
      showAppToast(context, '设定值必须在 0 ~ 2.5 V 之间', isError: true);
      return;
    }
    final gainId = _ch == 'cv' ? kParamDacCvGain : kParamDacCcGain;
    final offId = _ch == 'cv' ? kParamDacCvOffset : kParamDacCcOffset;
    final session = ref.read(powerSessionProvider);

    setState(() => _busy = true);
    try {
      if (!_cur.rawResetDone) {
        await session.paramSet(gainId, 10000);
        await session.paramSet(offId, 0);
      }
      if (_ch == 'cv') {
        await session.setDac(cv: v);
      } else {
        await session.setDac(cc: v);
      }
      setState(() {
        _cur.rawResetDone = true;
        _cur.activePoint = which;
      });
      if (mounted) {
        showAppToast(
            context, '已输出 ${v.toStringAsFixed(4)} V（原始未校准态），请用万用表测量并填入');
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _applyDacCalib({required bool saveToFlash}) async {
    if (!ref.read(connectionProvider).status.connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    if (saveToFlash && !ref.read(telemetryProvider).raw.isStandby) {
      showAppToast(context, '写入 Flash 必须在 STANDBY 待机态执行', isError: true);
      return;
    }
    final calc = _computeTwoPoint();
    if (calc == null || !calc.valid) {
      showAppToast(context, '计算系数超出安全范围 (Gain 0.85~1.15, Offset ±200mV)',
          isError: true);
      return;
    }

    final gainId = _ch == 'cv' ? kParamDacCvGain : kParamDacCcGain;
    final offId = _ch == 'cv' ? kParamDacCvOffset : kParamDacCcOffset;
    final session = ref.read(powerSessionProvider);
    setState(() => _busy = true);
    try {
      await session.paramSet(gainId, calc.gainX10000);
      await session.paramSet(offId, calc.offset01Mv);
      if (saveToFlash) {
        await session.sysAction(kSysActSaveCalib);
      }
      await session.paramGet(gainId);
      await Future.delayed(const Duration(milliseconds: 55));
      await session.paramGet(offId);
      setState(() => _cur.rawResetDone = false);
      if (mounted) {
        showAppToast(
          context,
          saveToFlash
              ? 'DAC_${_ch.toUpperCase()} 校准已写入并保存到 Flash'
              : 'DAC_${_ch.toUpperCase()} 校准已写入 RAM 生效（未存 Flash）',
        );
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _outputVerifyPoint(double v) async {
    if (!ref.read(connectionProvider).status.connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    final session = ref.read(powerSessionProvider);
    final clamped = double.parse(v.clamp(0.0, 2.5).toStringAsFixed(4));
    setState(() {
      _verifyNum = clamped;
      _verifyCtrl.text = clamped.toStringAsFixed(4);
      _busy = true;
    });
    try {
      if (_ch == 'cv') {
        await session.setDac(cv: clamped);
      } else {
        await session.setDac(cc: clamped);
      }
      setState(() {
        _verifyTarget = clamped;
        _verifyMeasCtrl.clear();
      });
      if (mounted) {
        showAppToast(
            context, '已输出抽检点 DAC_${_ch.toUpperCase()} = ${clamped.toStringAsFixed(4)} V');
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _applySingleParam(
      int id, String raw, int min, int max, String label) async {
    if (!ref.read(connectionProvider).status.connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    final v = int.tryParse(raw.trim());
    if (v == null || v < min || v > max) {
      showAppToast(context, '$label 需在 $min ~ $max 之间', isError: true);
      return;
    }
    final session = ref.read(powerSessionProvider);
    setState(() => _busy = true);
    try {
      await session.paramSet(id, v);
      await session.paramGet(id);
      if (mounted) {
        showAppToast(context, '已写入 $label = $v（如需掉电保存请点「全部存 Flash」）');
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, e.toString().replaceFirst('Exception: ', ''),
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final telState = widget.isActive
        ? ref.watch(telemetryProvider)
        : ref.read(telemetryProvider);
    final connected = widget.isActive
        ? ref.watch(connectionProvider.select((c) => c.status.connected))
        : ref.read(connectionProvider).status.connected;
    final info = widget.isActive
        ? ref.watch(deviceInfoProvider)
        : ref.read(deviceInfoProvider);
    final pv = widget.isActive
        ? ref.watch(paramsProvider)
        : ref.read(paramsProvider);
    final session = ref.read(powerSessionProvider);
    final cs = Theme.of(context).colorScheme;
    final tel = telState.raw;
    final adc = telState.adcRaw;
    final isStandby = tel.isStandby;

    final vddaMv = pv[kParamVddaMv] ?? 3300;
    final adcCvMv =
        adc.dacCv != null ? ((adc.dacCv! * vddaMv) / 4095.0).round() : null;
    final adcCcMv =
        adc.dacCc != null ? ((adc.dacCc! * vddaMv) / 4095.0).round() : null;
    final curAdcMv = _ch == 'cv' ? adcCvMv : adcCcMv;
    final curActualDac = _ch == 'cv' ? tel.dacCv : tel.dacCc;

    final gainId = _ch == 'cv' ? kParamDacCvGain : kParamDacCcGain;
    final offId = _ch == 'cv' ? kParamDacCvOffset : kParamDacCcOffset;
    final curGain = pv[gainId] ?? 10000;
    final curOffset = pv[offId] ?? 0;

    final calc = _computeTwoPoint();
    final verifyRefV = _verifyTarget ?? curActualDac;
    final verifyMeas = double.tryParse(_verifyMeasCtrl.text);
    final verifyErrMv = (verifyRefV != null && verifyMeas != null)
        ? (verifyMeas - verifyRefV) * 1000.0
        : null;

    final screenW = MediaQuery.sizeOf(context).width;
    final isDesktop = screenW >= 1024;

    final topBar = Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: isDesktop
            ? Row(
                children: [
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                        visualDensity: VisualDensity.compact),
                    segments: const [
                      ButtonSegment(
                          value: 'vout_lut',
                          label:
                              Text('输出多点校准', style: TextStyle(fontSize: 12))),
                      ButtonSegment(
                          value: 'calib',
                          label: Text('DAC两点', style: TextStyle(fontSize: 12))),
                      ButtonSegment(
                          value: 'sweep',
                          label:
                              Text('自动扫点', style: TextStyle(fontSize: 12))),
                    ],
                    selected: {_subTab},
                    onSelectionChanged: (s) =>
                        setState(() => _subTab = s.first),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: isStandby
                          ? Colors.green.withValues(alpha: 0.15)
                          : Colors.amber.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      tel.state,
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: isStandby
                            ? Colors.green.shade700
                            : Colors.amber.shade800,
                      ),
                    ),
                  ),
                  if (!isStandby) ...[
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () async {
                        try {
                          await session.setPower(false);
                        } catch (e) {
                          if (context.mounted) {
                            showAppToast(context, '$e', isError: true);
                          }
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFE11D48),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 32),
                      ),
                      icon: const Icon(Icons.power_off, size: 15),
                      label: const Text('先关输出', style: TextStyle(fontSize: 11)),
                    ),
                  ],
                  const SizedBox(width: 14),
                  Expanded(
                    child: Wrap(
                      spacing: 12,
                      children: [
                        Text(
                          'CV: ${tel.dacCv?.toStringAsFixed(4) ?? '-.----'}V / ${adcCvMv ?? '--'}mV',
                          style: kMonoStyle.copyWith(
                              fontSize: 11, color: cs.onSurfaceVariant),
                        ),
                        Text(
                          'CC: ${tel.dacCc?.toStringAsFixed(4) ?? '-.----'}V / ${adcCcMv ?? '--'}mV',
                          style: kMonoStyle.copyWith(
                              fontSize: 11, color: cs.onSurfaceVariant),
                        ),
                        Text(
                          'I0: ${info.izero}',
                          style: kMonoStyle.copyWith(
                              fontSize: 11, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: (_busy || !connected)
                        ? null
                        : () => _refreshAllParams(),
                    style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 32)),
                    icon: const Icon(Icons.refresh, size: 15),
                    label: const Text('读取全部', style: TextStyle(fontSize: 11)),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: (_busy || !connected || !isStandby)
                        ? null
                        : () async {
                            setState(() => _busy = true);
                            try {
                              await session.sysAction(kSysActResetCalib);
                              _drafts['cv']!.reset();
                              _drafts['cc']!.reset();
                              await _refreshAllParams(silent: true);
                              if (context.mounted) {
                                showAppToast(
                                    context, '已恢复 DAC 出厂默认校准并写入 Flash');
                              }
                            } catch (e) {
                              if (context.mounted) {
                                showAppToast(context, '$e', isError: true);
                              }
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 32)),
                    icon: const Icon(Icons.restart_alt, size: 15),
                    label: const Text('恢复默认', style: TextStyle(fontSize: 11)),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.icon(
                    onPressed: (_busy || !connected || !isStandby)
                        ? null
                        : () async {
                            setState(() => _busy = true);
                            try {
                              await session.sysAction(kSysActSaveCalib);
                              if (context.mounted) {
                                showAppToast(
                                    context, '全部 DAC/ADC 校准参数已保存到 Flash');
                              }
                            } catch (e) {
                              if (context.mounted) {
                                showAppToast(context, '$e', isError: true);
                              }
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        minimumSize: const Size(0, 32)),
                    icon: const Icon(Icons.save, size: 15),
                    label: const Text('全部存 Flash',
                        style: TextStyle(fontSize: 11)),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SegmentedButton<String>(
                          showSelectedIcon: false,
                          style: const ButtonStyle(
                              visualDensity: VisualDensity.compact),
                          segments: const [
                            ButtonSegment(
                                value: 'vout_lut',
                                label: Text('多点校准',
                                    style: TextStyle(fontSize: 11))),
                            ButtonSegment(
                                value: 'calib',
                                label: Text('DAC两点',
                                    style: TextStyle(fontSize: 11))),
                            ButtonSegment(
                                value: 'sweep',
                                label: Text('自动扫点',
                                    style: TextStyle(fontSize: 11))),
                          ],
                          selected: {_subTab},
                          onSelectionChanged: (s) =>
                              setState(() => _subTab = s.first),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: isStandby
                              ? Colors.green.withValues(alpha: 0.15)
                              : Colors.amber.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          tel.state,
                          style: kMonoStyle.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: isStandby
                                ? Colors.green.shade700
                                : Colors.amber.shade800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!isStandby) ...[
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: () async {
                        try {
                          await session.setPower(false);
                        } catch (e) {
                          if (context.mounted) {
                            showAppToast(context, '$e', isError: true);
                          }
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFE11D48),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 36),
                      ),
                      icon: const Icon(Icons.power_off, size: 16),
                      label: const Text('先关闭输出 OFF 进入待机态'),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        'CV: ${tel.dacCv?.toStringAsFixed(4) ?? '-.----'}V / ${adcCvMv ?? '--'}mV',
                        style: kMonoStyle.copyWith(
                            fontSize: 11, color: cs.onSurfaceVariant),
                      ),
                      Text(
                        'CC: ${tel.dacCc?.toStringAsFixed(4) ?? '-.----'}V / ${adcCcMv ?? '--'}mV',
                        style: kMonoStyle.copyWith(
                            fontSize: 11, color: cs.onSurfaceVariant),
                      ),
                      Text(
                        'I0: ${info.izero}',
                        style: kMonoStyle.copyWith(
                            fontSize: 11, color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: (_busy || !connected)
                              ? null
                              : () => _refreshAllParams(),
                          style: FilledButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              minimumSize: const Size(0, 34)),
                          icon: const Icon(Icons.refresh, size: 15),
                          label: const Text('读取全部',
                              style: TextStyle(fontSize: 11)),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed:
                              (_busy || !connected || !isStandby)
                                  ? null
                                  : () async {
                                      setState(() => _busy = true);
                                      try {
                                        await session.sysAction(kSysActResetCalib);
                                        _drafts['cv']!.reset();
                                        _drafts['cc']!.reset();
                                        await _refreshAllParams(silent: true);
                                        if (context.mounted) {
                                          showAppToast(context,
                                              '已恢复 DAC 出厂默认校准并写入 Flash');
                                        }
                                      } catch (e) {
                                        if (context.mounted) {
                                          showAppToast(context, '$e',
                                              isError: true);
                                        }
                                      } finally {
                                        if (mounted) {
                                          setState(() => _busy = false);
                                        }
                                      }
                                    },
                          style: OutlinedButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              minimumSize: const Size(0, 34)),
                          icon: const Icon(Icons.restart_alt, size: 15),
                          label: const Text('恢复默认',
                              style: TextStyle(fontSize: 11)),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed:
                              (_busy || !connected || !isStandby)
                                  ? null
                                  : () async {
                                      setState(() => _busy = true);
                                      try {
                                        await session.sysAction(kSysActSaveCalib);
                                        if (context.mounted) {
                                          showAppToast(context,
                                              '全部 DAC/ADC 校准参数已保存到 Flash');
                                        }
                                      } catch (e) {
                                        if (context.mounted) {
                                          showAppToast(context, '$e',
                                              isError: true);
                                        }
                                      } finally {
                                        if (mounted) {
                                          setState(() => _busy = false);
                                        }
                                      }
                                    },
                          style: FilledButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              minimumSize: const Size(0, 34)),
                          icon: const Icon(Icons.save, size: 15),
                          label: const Text('存 Flash',
                              style: TextStyle(fontSize: 11)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );

    final twoPointCard = Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('DAC 两点线性校准',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  Text('输出设定值 → 填入万用表实测值 → 自动计算增益/零偏并写入 Flash',
                      style: TextStyle(
                          fontSize: 11, color: cs.onSurfaceVariant)),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                          value: 'cv',
                          label: Text('DAC_CV (PA8/电压)',
                              style: TextStyle(fontSize: 12))),
                      ButtonSegment(
                          value: 'cc',
                          label: Text('DAC_CC (PA9/限流)',
                              style: TextStyle(fontSize: 12))),
                    ],
                    selected: {_ch},
                    onSelectionChanged: (s) => setState(() => _ch = s.first),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '当前生效: Gain=${(curGain / 10000.0).toStringAsFixed(4)} ($curGain) · '
                      'Offset=${curOffset >= 0 ? '+' : ''}${(curOffset / 10.0).toStringAsFixed(1)} mV ($curOffset)',
                      style: kMonoStyle.copyWith(
                          fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _buildPointCard(
                    which: 'low',
                    title: '第 1 点 · 低点 (推荐 0.25V)',
                    setCtrl: _cur.setLow,
                    measCtrl: _cur.measLow,
                    curAdcMv: curAdcMv,
                    connected: connected,
                    isStandby: isStandby,
                    cs: cs,
                  ),
                  const SizedBox(height: 8),
                  _buildPointCard(
                    which: 'high',
                    title: '第 2 点 · 高点 (推荐 2.25V)',
                    setCtrl: _cur.setHigh,
                    measCtrl: _cur.measHigh,
                    curAdcMv: curAdcMv,
                    connected: connected,
                    isStandby: isStandby,
                    cs: cs,
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (calc != null) ...[
                          Text(
                            '实测硬件偏差: ${calc.hwErrPct >= 0 ? '+' : ''}${calc.hwErrPct.toStringAsFixed(2)}% '
                            '(硬件零偏 ${calc.hwOffsetMv >= 0 ? '+' : ''}${calc.hwOffsetMv.toStringAsFixed(1)} mV)',
                            style: kMonoStyle.copyWith(fontSize: 11),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '拟写入补偿: Gain=${(calc.gainX10000 / 10000.0).toStringAsFixed(4)} (${calc.gainX10000}) · '
                            'Offset=${calc.offset01Mv >= 0 ? '+' : ''}${(calc.offset01Mv / 10.0).toStringAsFixed(1)} mV',
                            style: kMonoStyle.copyWith(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: calc.valid
                                  ? Colors.green.shade700
                                  : Colors.red.shade600,
                            ),
                          ),
                        ] else
                          Text(
                            '依次点第 1/2 点「输出」并填入万用表实测电压，自动计算线性补偿系数。',
                            style: TextStyle(
                                fontSize: 11, color: cs.onSurfaceVariant),
                          ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: (_busy ||
                                        !connected ||
                                        calc == null ||
                                        !calc.valid)
                                    ? null
                                    : () => _applyDacCalib(saveToFlash: false),
                                child: const Text('仅写 RAM 试测',
                                    style: TextStyle(fontSize: 12)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: (_busy ||
                                        !connected ||
                                        !isStandby ||
                                        calc == null ||
                                        !calc.valid)
                                    ? null
                                    : () => _applyDacCalib(saveToFlash: true),
                                icon: const Icon(Icons.save, size: 16),
                                label: const Text('写入并存 Flash',
                                    style: TextStyle(fontSize: 12)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );

    final verifyCard = Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('校准后全范围复测 (DAC_${_ch.toUpperCase()} · 0~2.5V)',
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: _kVerifyPoints
                        .map((v) => ChoiceChip(
                              label: Text('${v.toStringAsFixed(2)}V',
                                  style: kMonoStyle.copyWith(fontSize: 11)),
                              selected: _verifyTarget != null &&
                                  (_verifyTarget! - v).abs() < 0.0005,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_busy || !connected)
                                  ? null
                                  : (_) => _outputVerifyPoint(v),
                            ))
                        .toList(),
                  ),
                  Slider(
                    min: 0.0,
                    max: 2.5,
                    divisions: 500,
                    value: _verifyNum.clamp(0.0, 2.5),
                    onChanged: (v) {
                      setState(() {
                        _verifyNum = v;
                        _verifyCtrl.text = v.toStringAsFixed(4);
                      });
                    },
                    onChangeEnd: (v) {
                      if (connected) _outputVerifyPoint(v);
                    },
                  ),
                  Row(
                    children: [
                      IconButton.filledTonal(
                        onPressed: () {
                          final base =
                              double.tryParse(_verifyCtrl.text) ?? _verifyNum;
                          final next = (base - 0.01).clamp(0.0, 2.5);
                          setState(() {
                            _verifyNum = next;
                            _verifyCtrl.text = next.toStringAsFixed(4);
                          });
                        },
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.remove, size: 16),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _verifyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          textAlign: TextAlign.right,
                          style: kMonoStyle.copyWith(
                              fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filledTonal(
                        onPressed: () {
                          final base =
                              double.tryParse(_verifyCtrl.text) ?? _verifyNum;
                          final next = (base + 0.01).clamp(0.0, 2.5);
                          setState(() {
                            _verifyNum = next;
                            _verifyCtrl.text = next.toStringAsFixed(4);
                          });
                        },
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.add, size: 16),
                      ),
                      const SizedBox(width: 6),
                      FilledButton(
                        onPressed: (_busy || !connected)
                            ? null
                            : () {
                                final v = double.tryParse(_verifyCtrl.text);
                                if (v == null || v < 0 || v > 2.5) {
                                  showAppToast(
                                      context, '请输入 0 ~ 2.5 V 之间的复测电压',
                                      isError: true);
                                  return;
                                }
                                _outputVerifyPoint(v);
                              },
                        child: const Text('输出复测',
                            style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '当前设定: ${curActualDac != null ? '${curActualDac.toStringAsFixed(4)} V' : '--'}',
                              style: kMonoStyle.copyWith(fontSize: 11),
                            ),
                            Text(
                              'ADC回采: ${curAdcMv != null ? '${(curAdcMv / 1000.0).toStringAsFixed(3)} V' : '--'}',
                              style: kMonoStyle.copyWith(fontSize: 11),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _verifyMeasCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                textAlign: TextAlign.right,
                                style: kMonoStyle.copyWith(fontSize: 12),
                                decoration: const InputDecoration(
                                    hintText: '填万用表复测 (V)'),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              verifyErrMv != null
                                  ? '${verifyErrMv >= 0 ? '+' : ''}${verifyErrMv.toStringAsFixed(1)} mV'
                                  : '误差 --',
                              style: kMonoStyle.copyWith(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: verifyErrMv == null
                                    ? cs.onSurfaceVariant
                                    : (verifyErrMv.abs() <= 2.0
                                        ? Colors.green.shade700
                                        : Colors.amber.shade800),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );

    final adcCalibCard = Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('ADC 基准与电流标定',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('VDDA 自动反推基准 (1.2V VREFINT)',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600)),
                              Text('每次上电自动采样内部基准计算',
                                  style: TextStyle(fontSize: 10)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '$vddaMv mV',
                            style: kMonoStyle.copyWith(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.green.shade700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const Text('电流采样灵敏度 (mV/A)',
                                style: TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w600)),
                            const Spacer(),
                            ActionChip(
                              label: const Text('A1(100)',
                                  style: TextStyle(fontSize: 10)),
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  setState(() => _isenseCtrl.text = '100'),
                            ),
                            const SizedBox(width: 4),
                            ActionChip(
                              label: const Text('A2(250)',
                                  style: TextStyle(fontSize: 10)),
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  setState(() => _isenseCtrl.text = '250'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _isenseCtrl,
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.right,
                                style: kMonoStyle.copyWith(
                                    fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: (_busy || !connected)
                                  ? null
                                  : () => _applySingleParam(
                                      kParamIsenseMvPerA,
                                      _isenseCtrl.text,
                                      20,
                                      500,
                                      '电流灵敏度'),
                              child: const Text('写入',
                                  style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('空载电流零偏校准',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600)),
                              Text(
                                'CH2 原始: ${adc.iout ?? '----'} · 当前零偏 I0=${info.izero}',
                                style: kMonoStyle.copyWith(
                                    fontSize: 10, color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        FilledButton.tonal(
                          onPressed: (_busy || !connected)
                              ? null
                              : () async {
                                  setState(() => _busy = true);
                                  try {
                                    await session.sysAction(kSysActCalZero);
                                    await Future.delayed(
                                        const Duration(milliseconds: 60));
                                    await session.sysAction(kSysActGetInfo);
                                    if (context.mounted) {
                                      showAppToast(context, '空载电流校零完成');
                                    }
                                  } catch (e) {
                                    if (context.mounted) {
                                      showAppToast(context, '$e',
                                          isError: true);
                                    }
                                  } finally {
                                    if (mounted) setState(() => _busy = false);
                                  }
                                },
                          child: const Text('空载校零',
                              style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );

    final paramTableCard = Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('校准参数明细 (0x04~0x09)',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.bold)),
                      Text('支持单项直接微调', style: TextStyle(fontSize: 11)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (final row in _kCalibRows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 5,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '0x${row.id.toRadixString(16).padLeft(2, '0').toUpperCase()} ${row.label}',
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500),
                                ),
                                Text(
                                  '当前: ${pv[row.id] ?? row.def} ${row.unit}',
                                  style: kMonoStyle.copyWith(
                                      fontSize: 10, color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            flex: 4,
                            child: TextField(
                              controller: _manualCtrls[row.id],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      signed: true),
                              textAlign: TextAlign.right,
                              style: kMonoStyle.copyWith(
                                  fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(width: 6),
                          FilledButton.tonal(
                            onPressed: (_busy || !connected)
                                ? null
                                : () => _applySingleParam(
                                      row.id,
                                      _manualCtrls[row.id]!.text,
                                      row.min,
                                      row.max,
                                      row.label,
                                    ),
                            style: FilledButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              minimumSize: const Size(0, 34),
                            ),
                            child: const Text('写入',
                                style: TextStyle(fontSize: 11)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
    );

    if (isDesktop) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            topBar,
            const SizedBox(height: 12),
            Expanded(
              child: SmoothSwitchTransition(
                child: _subTab == 'vout_lut'
                    ? const VoutLutCalibPanel(
                        key: ValueKey('calib_vout_lut_desktop'),
                        isDesktop: true,
                      )
                    : _subTab == 'sweep'
                        ? const SweepTestPanel(
                            key: ValueKey('calib_sweep_desktop'),
                            isDesktop: true,
                          )
                        : Row(
                        key: const ValueKey('calib_twopoint_desktop'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 7,
                            child: ListView(
                              children: [
                                twoPointCard,
                                const SizedBox(height: 12),
                                verifyCard,
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 5,
                            child: ListView(
                              children: [
                                adcCalibCard,
                                const SizedBox(height: 12),
                                paramTableCard,
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        topBar,
        const SizedBox(height: 12),
        SmoothSwitchTransition(
          child: _subTab == 'vout_lut'
              ? const VoutLutCalibPanel(
                  key: ValueKey('calib_vout_lut_mobile'),
                  isDesktop: false,
                )
              : _subTab == 'sweep'
                  ? const SweepTestPanel(
                      key: ValueKey('calib_sweep_mobile'),
                      isDesktop: false,
                    )
                  : Column(
                  key: const ValueKey('calib_twopoint_mobile'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    twoPointCard,
                    const SizedBox(height: 12),
                    verifyCard,
                    const SizedBox(height: 12),
                    adcCalibCard,
                    const SizedBox(height: 12),
                    paramTableCard,
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildPointCard({
    required String which,
    required String title,
    required TextEditingController setCtrl,
    required TextEditingController measCtrl,
    required int? curAdcMv,
    required bool connected,
    required bool isStandby,
    required ColorScheme cs,
  }) {
    final isActive = _cur.activePoint == which;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isActive
            ? Colors.green.withValues(alpha: 0.08)
            : cs.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isActive
              ? Colors.green.withValues(alpha: 0.45)
              : cs.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 92,
                child: TextField(
                  controller: setCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.right,
                  style: kMonoStyle.copyWith(
                      fontSize: 12, fontWeight: FontWeight.w600),
                  decoration: const InputDecoration(hintText: '设定V'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 6),
              FilledButton.tonalIcon(
                onPressed: (_busy || !connected || !isStandby)
                    ? null
                    : () => _outputRawPoint(which),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 36),
                ),
                icon: const Icon(Icons.send, size: 13),
                label: const Text('输出', style: TextStyle(fontSize: 11)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: measCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.right,
                  style: kMonoStyle.copyWith(
                      fontSize: 12, fontWeight: FontWeight.w600),
                  decoration: const InputDecoration(hintText: '万用表实测V'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 4),
              TextButton(
                onPressed: curAdcMv == null
                    ? null
                    : () {
                        setState(() {
                          measCtrl.text = (curAdcMv / 1000.0).toStringAsFixed(4);
                        });
                      },
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 34),
                ),
                child: const Text('填回采', style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
