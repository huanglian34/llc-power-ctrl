import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import '../widgets/motion_widgets.dart';
import '../widgets/prism_components.dart';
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
    this.id,
    this.label,
    this.unit,
    this.def,
    this.min,
    this.max,
  );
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
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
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
          context,
          '已输出 ${v.toStringAsFixed(4)} V（原始未校准态），请用万用表测量并填入',
        );
      }
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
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
      showAppToast(
        context,
        '计算系数超出安全范围 (Gain 0.85~1.15, Offset ±200mV)',
        isError: true,
      );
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
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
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
          context,
          '已输出抽检点 DAC_${_ch.toUpperCase()} = ${clamped.toStringAsFixed(4)} V',
        );
      }
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _applySingleParam(
    int id,
    String raw,
    int min,
    int max,
    String label,
  ) async {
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
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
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
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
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

    final isDesktop = MediaQuery.sizeOf(context).width >= 1024;
    final bottomPad = context.bottomInset + 24;

    final topBar = PrismCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: isDesktop
          ? Row(
              children: [
                SizedBox(
                  width: 280,
                  child: PrismSegmentBar<String>(
                    height: 34,
                    fontSize: 11.5,
                    segments: const [
                      ('vout_lut', '输出多点校准'),
                      ('calib', 'DAC两点'),
                      ('sweep', '自动扫点'),
                    ],
                    value: _subTab,
                    onChanged: (v) => setState(() => _subTab = v),
                  ),
                ),
                const SizedBox(width: 10),
                PrismBadge(
                  label: tel.state,
                  color: isStandby
                      ? AppAccents.success(dark)
                      : AppAccents.warning(dark),
                  mono: true,
                ),
                if (!isStandby) ...[
                  const SizedBox(width: 8),
                  PrismButton.destructive(
                    label: '先关输出',
                    glyph: AppGlyphs.powerOff,
                    height: 30,
                    fontSize: 11,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: () async {
                      try {
                        await session.setPower(false);
                      } catch (e) {
                        if (context.mounted) {
                          showAppToast(context, '$e', isError: true);
                        }
                      }
                    },
                  ),
                ],
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    spacing: 12,
                    children: [
                      Text(
                        'CV: ${tel.dacCv?.toStringAsFixed(4) ?? '-.----'}V / ${adcCvMv ?? '--'}mV',
                        style: kMonoStyle.copyWith(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        'CC: ${tel.dacCc?.toStringAsFixed(4) ?? '-.----'}V / ${adcCcMv ?? '--'}mV',
                        style: kMonoStyle.copyWith(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        'I0: ${info.izero}',
                        style: kMonoStyle.copyWith(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                PrismButton.tonal(
                  label: '读取全部',
                  glyph: AppGlyphs.refresh,
                  height: 32,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed:
                      (_busy || !connected) ? null : () => _refreshAllParams(),
                ),
                const SizedBox(width: 6),
                PrismButton.outline(
                  label: '恢复默认',
                  glyph: AppGlyphs.rotateCcw,
                  height: 32,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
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
                              showAppToast(context, '已恢复 DAC 出厂默认校准并写入 Flash');
                            }
                          } catch (e) {
                            if (context.mounted) {
                              showAppToast(context, '$e', isError: true);
                            }
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                ),
                const SizedBox(width: 6),
                PrismButton(
                  label: '全部存 Flash',
                  glyph: AppGlyphs.save,
                  height: 32,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  onPressed: (_busy || !connected || !isStandby)
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          try {
                            await session.sysAction(kSysActSaveCalib);
                            if (context.mounted) {
                              showAppToast(context, '全部 DAC/ADC 校准参数已保存到 Flash');
                            }
                          } catch (e) {
                            if (context.mounted) {
                              showAppToast(context, '$e', isError: true);
                            }
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: PrismSegmentBar<String>(
                        height: 34,
                        fontSize: 11,
                        segments: const [
                          ('vout_lut', '多点校准'),
                          ('calib', 'DAC两点'),
                          ('sweep', '自动扫点'),
                        ],
                        value: _subTab,
                        onChanged: (v) => setState(() => _subTab = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PrismBadge(
                      label: tel.state,
                      color: isStandby
                          ? AppAccents.success(dark)
                          : AppAccents.warning(dark),
                      mono: true,
                    ),
                  ],
                ),
                if (!isStandby) ...[
                  const SizedBox(height: 8),
                  PrismButton.destructive(
                    label: '先关闭输出 OFF 进入待机态',
                    glyph: AppGlyphs.powerOff,
                    height: 36,
                    expand: true,
                    onPressed: () async {
                      try {
                        await session.setPower(false);
                      } catch (e) {
                        if (context.mounted) {
                          showAppToast(context, '$e', isError: true);
                        }
                      }
                    },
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
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      'CC: ${tel.dacCc?.toStringAsFixed(4) ?? '-.----'}V / ${adcCcMv ?? '--'}mV',
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      'I0: ${info.izero}',
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: PrismButton.tonal(
                        label: '读取全部',
                        glyph: AppGlyphs.refresh,
                        height: 34,
                        fontSize: 11,
                        expand: true,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        onPressed: (_busy || !connected)
                            ? null
                            : () => _refreshAllParams(),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: PrismButton.outline(
                        label: '恢复默认',
                        glyph: AppGlyphs.rotateCcw,
                        height: 34,
                        fontSize: 11,
                        expand: true,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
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
                                      context,
                                      '已恢复 DAC 出厂默认校准并写入 Flash',
                                    );
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    showAppToast(context, '$e', isError: true);
                                  }
                                } finally {
                                  if (mounted) setState(() => _busy = false);
                                }
                              },
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: PrismButton(
                        label: '存 Flash',
                        glyph: AppGlyphs.save,
                        height: 34,
                        fontSize: 11,
                        expand: true,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        onPressed: (_busy || !connected || !isStandby)
                            ? null
                            : () async {
                                setState(() => _busy = true);
                                try {
                                  await session.sysAction(kSysActSaveCalib);
                                  if (context.mounted) {
                                    showAppToast(
                                      context,
                                      '全部 DAC/ADC 校准参数已保存到 Flash',
                                    );
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    showAppToast(context, '$e', isError: true);
                                  }
                                } finally {
                                  if (mounted) setState(() => _busy = false);
                                }
                              },
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );

    final twoPointCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'DAC 两点线性校准',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '输出设定值 → 填入万用表实测值 → 自动计算增益/零偏并写入 Flash',
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          PrismSegmentBar<String>(
            height: 34,
            fontSize: 11.5,
            segments: const [
              ('cv', 'DAC_CV (PA8/电压)'),
              ('cc', 'DAC_CC (PA9/限流)'),
            ],
            value: _ch,
            onChanged: (v) => setState(() => _ch = v),
          ),
          const SizedBox(height: 10),
          PrismInsetBox(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              '当前生效: Gain=${(curGain / 10000.0).toStringAsFixed(4)} ($curGain) · '
              'Offset=${curOffset >= 0 ? '+' : ''}${(curOffset / 10.0).toStringAsFixed(1)} mV ($curOffset)',
              style: kMonoStyle.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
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
            dark: dark,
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
            dark: dark,
          ),
          const SizedBox(height: 10),
          PrismInsetBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (calc != null) ...[
                  Text(
                    '实测硬件偏差: ${calc.hwErrPct >= 0 ? '+' : ''}${calc.hwErrPct.toStringAsFixed(2)}% '
                    '(硬件零偏 ${calc.hwOffsetMv >= 0 ? '+' : ''}${calc.hwOffsetMv.toStringAsFixed(1)} mV)',
                    style: kMonoStyle.copyWith(
                      fontSize: 11,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '拟写入补偿: Gain=${(calc.gainX10000 / 10000.0).toStringAsFixed(4)} (${calc.gainX10000}) · '
                    'Offset=${calc.offset01Mv >= 0 ? '+' : ''}${(calc.offset01Mv / 10.0).toStringAsFixed(1)} mV',
                    style: kMonoStyle.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: calc.valid
                          ? AppAccents.success(dark)
                          : AppAccents.danger(dark),
                    ),
                  ),
                ] else
                  Text(
                    '依次点第 1/2 点「输出」并填入万用表实测电压，自动计算线性补偿系数。',
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: PrismButton.outline(
                        label: '仅写 RAM 试测',
                        height: 36,
                        expand: true,
                        onPressed: (_busy ||
                                !connected ||
                                calc == null ||
                                !calc.valid)
                            ? null
                            : () => _applyDacCalib(saveToFlash: false),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: PrismButton(
                        label: '写入并存 Flash',
                        glyph: AppGlyphs.save,
                        height: 36,
                        expand: true,
                        onPressed: (_busy ||
                                !connected ||
                                !isStandby ||
                                calc == null ||
                                !calc.valid)
                            ? null
                            : () => _applyDacCalib(saveToFlash: true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final verifyCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '校准后全范围复测 (DAC_${_ch.toUpperCase()} · 0~2.5V)',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _kVerifyPoints
                .map(
                  (v) => PrismFilterChip(
                    label: '${v.toStringAsFixed(2)}V',
                    mono: true,
                    selected: _verifyTarget != null &&
                        (_verifyTarget! - v).abs() < 0.0005,
                    onTap: (_busy || !connected)
                        ? null
                        : () => _outputVerifyPoint(v),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 4),
          PrismSlider(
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
              PrismIconBtn(
                glyph: AppGlyphs.remove,
                tonal: true,
                size: 32,
                iconSize: 15,
                onPressed: () {
                  final base = double.tryParse(_verifyCtrl.text) ?? _verifyNum;
                  final next = (base - 0.01).clamp(0.0, 2.5);
                  setState(() {
                    _verifyNum = next;
                    _verifyCtrl.text = next.toStringAsFixed(4);
                  });
                },
              ),
              const SizedBox(width: 6),
              Expanded(
                child: PrismTextField(
                  controller: _verifyCtrl,
                  height: 34,
                  radius: 10,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.right,
                  style: kMonoStyle.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              PrismIconBtn(
                glyph: AppGlyphs.add,
                tonal: true,
                size: 32,
                iconSize: 15,
                onPressed: () {
                  final base = double.tryParse(_verifyCtrl.text) ?? _verifyNum;
                  final next = (base + 0.01).clamp(0.0, 2.5);
                  setState(() {
                    _verifyNum = next;
                    _verifyCtrl.text = next.toStringAsFixed(4);
                  });
                },
              ),
              const SizedBox(width: 6),
              PrismButton(
                label: '输出复测',
                height: 34,
                onPressed: (_busy || !connected)
                    ? null
                    : () {
                        final v = double.tryParse(_verifyCtrl.text);
                        if (v == null || v < 0 || v > 2.5) {
                          showAppToast(
                            context,
                            '请输入 0 ~ 2.5 V 之间的复测电压',
                            isError: true,
                          );
                          return;
                        }
                        _outputVerifyPoint(v);
                      },
              ),
            ],
          ),
          const SizedBox(height: 10),
          PrismInsetBox(
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '当前设定: ${curActualDac != null ? '${curActualDac.toStringAsFixed(4)} V' : '--'}',
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        color: cs.onSurface,
                      ),
                    ),
                    Text(
                      'ADC回采: ${curAdcMv != null ? '${(curAdcMv / 1000.0).toStringAsFixed(3)} V' : '--'}',
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: PrismTextField(
                        controller: _verifyMeasCtrl,
                        height: 34,
                        radius: 10,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        textAlign: TextAlign.right,
                        hintText: '填万用表复测 (V)',
                        style: kMonoStyle.copyWith(fontSize: 12),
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
                                ? AppAccents.success(dark)
                                : AppAccents.warning(dark)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final adcCalibCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'ADC 基准与电流标定',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 10),
          PrismInsetBox(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'VDDA 自动反推基准 (1.2V VREFINT)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      Text(
                        '每次上电自动采样内部基准计算',
                        style: TextStyle(
                          fontSize: 10,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                PrismBadge(
                  label: '$vddaMv mV',
                  color: AppAccents.success(dark),
                  mono: true,
                  fontSize: 11.5,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          PrismInsetBox(
            child: Column(
              children: [
                Row(
                  children: [
                    Text(
                      '电流采样灵敏度 (mV/A)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const Spacer(),
                    PrismFilterChip(
                      label: 'A1(100)',
                      height: 24,
                      fontSize: 10,
                      selected: _isenseCtrl.text.trim() == '100',
                      onTap: () => setState(() => _isenseCtrl.text = '100'),
                    ),
                    const SizedBox(width: 4),
                    PrismFilterChip(
                      label: 'A2(250)',
                      height: 24,
                      fontSize: 10,
                      selected: _isenseCtrl.text.trim() == '250',
                      onTap: () => setState(() => _isenseCtrl.text = '250'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: PrismTextField(
                        controller: _isenseCtrl,
                        height: 34,
                        radius: 10,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.right,
                        style: kMonoStyle.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PrismButton(
                      label: '写入',
                      height: 34,
                      onPressed: (_busy || !connected)
                          ? null
                          : () => _applySingleParam(
                                kParamIsenseMvPerA,
                                _isenseCtrl.text,
                                20,
                                500,
                                '电流灵敏度',
                              ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          PrismInsetBox(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '空载电流零偏校准',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      Text(
                        'CH2 原始: ${adc.iout ?? '----'} · 当前零偏 I0=${info.izero}',
                        style: kMonoStyle.copyWith(
                          fontSize: 10,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                PrismButton.tonal(
                  label: '空载校零',
                  height: 32,
                  onPressed: (_busy || !connected)
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          try {
                            await session.sysAction(kSysActCalZero);
                            await Future.delayed(
                              const Duration(milliseconds: 60),
                            );
                            await session.sysAction(kSysActGetInfo);
                            if (context.mounted) {
                              showAppToast(context, '空载电流校零完成');
                            }
                          } catch (e) {
                            if (context.mounted) {
                              showAppToast(context, '$e', isError: true);
                            }
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final paramTableCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '校准参数明细 (0x04~0x09)',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              Text(
                '支持单项直接微调',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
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
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurface,
                          ),
                        ),
                        Text(
                          '当前: ${pv[row.id] ?? row.def} ${row.unit}',
                          style: kMonoStyle.copyWith(
                            fontSize: 10,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: PrismTextField(
                      controller: _manualCtrls[row.id],
                      height: 34,
                      radius: 10,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                      ),
                      textAlign: TextAlign.right,
                      style: kMonoStyle.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PrismButton.tonal(
                    label: '写入',
                    height: 34,
                    fontSize: 11,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    onPressed: (_busy || !connected)
                        ? null
                        : () => _applySingleParam(
                              row.id,
                              _manualCtrls[row.id]!.text,
                              row.min,
                              row.max,
                              row.label,
                            ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    if (isDesktop) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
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
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(14, 4, 14, bottomPad),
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
    required bool dark,
  }) {
    final isActive = _cur.activePoint == which;
    final okColor = AppAccents.success(dark);
    return PrismInsetBox(
      color: isActive ? okColor.withValues(alpha: dark ? 0.14 : 0.08) : null,
      borderColor: isActive ? okColor.withValues(alpha: 0.45) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 92,
                child: PrismTextField(
                  controller: setCtrl,
                  height: 34,
                  radius: 10,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.right,
                  hintText: '设定V',
                  style: kMonoStyle.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 6),
              PrismButton.tonal(
                label: '输出',
                glyph: AppGlyphs.send,
                height: 34,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed: (_busy || !connected || !isStandby)
                    ? null
                    : () => _outputRawPoint(which),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: PrismTextField(
                  controller: measCtrl,
                  height: 34,
                  radius: 10,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.right,
                  hintText: '万用表实测V',
                  style: kMonoStyle.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 4),
              PrismButton.ghost(
                label: '填回采',
                height: 32,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                onPressed: curAdcMv == null
                    ? null
                    : () {
                        setState(() {
                          measCtrl.text = (curAdcMv / 1000.0).toStringAsFixed(4);
                        });
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
