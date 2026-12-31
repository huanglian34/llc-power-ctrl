import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import 'prism_components.dart';

const List<double> _kDefaultDacScheduleV = [
  2.4000,
  2.2500,
  2.0500,
  1.8000,
  1.5000,
  1.2000,
  0.9000,
  0.6000,
  0.4000,
  0.2000,
];

const List<double> _kSpotCheckVolts = [44.0, 48.0, 56.5, 62.5, 70.0, 75.0];

final List<TextInputFormatter> _kDecimalFormatters = [
  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
];

class _LutRowDraft {
  final TextEditingController dacCtrl;
  final TextEditingController voutCtrl;
  int adcRaw;

  _LutRowDraft({required double dacV, double? voutV, this.adcRaw = 0})
      : dacCtrl = TextEditingController(text: dacV.toStringAsFixed(4)),
        voutCtrl = TextEditingController(
          text: voutV != null ? voutV.toStringAsFixed(3) : '',
        );

  void dispose() {
    dacCtrl.dispose();
    voutCtrl.dispose();
  }
}

class VoutLutCalibPanel extends ConsumerStatefulWidget {
  final bool isDesktop;

  const VoutLutCalibPanel({super.key, required this.isDesktop});

  @override
  ConsumerState<VoutLutCalibPanel> createState() => _VoutLutCalibPanelState();
}

class _VoutLutCalibPanelState extends ConsumerState<VoutLutCalibPanel> {
  final List<_LutRowDraft> _rows = [];
  int? _activeRowIdx;
  bool _busy = false;
  bool _rawResetDone = false;
  int _deviceActiveCount = 0;
  bool _deviceAdcCalActive = false;

  final _spotSetCtrl = TextEditingController(text: '60.00');
  final _spotMeasCtrl = TextEditingController();
  double _spotSliderV = 60.0;
  double? _spotTargetV;
  final _rng = math.Random();

  @override
  void initState() {
    super.initState();
    _loadDefaultSchedule();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.read(connectionProvider).status.connected) {
        _readFromDevice(silent: true);
      }
    });
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    _spotSetCtrl.dispose();
    _spotMeasCtrl.dispose();
    super.dispose();
  }

  void _loadDefaultSchedule() {
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    for (final d in _kDefaultDacScheduleV) {
      _rows.add(_LutRowDraft(dacV: d));
    }
    _activeRowIdx = null;
  }

  void _addRow() {
    if (_rows.length >= kVoutCalMaxPoints) {
      showAppToast(context, '最多支持 $kVoutCalMaxPoints 个校准点', isError: true);
      return;
    }
    var nextDac = 1.25;
    if (_rows.isNotEmpty) {
      final last = double.tryParse(_rows.last.dacCtrl.text) ?? 0.5;
      nextDac = (last - 0.1).clamp(0.0, 2.5);
    }
    setState(() => _rows.add(_LutRowDraft(dacV: nextDac)));
  }

  void _removeRow(int idx) {
    if (_rows.length <= 2) {
      showAppToast(context, '至少保留 2 个校准点', isError: true);
      return;
    }
    setState(() {
      _rows[idx].dispose();
      _rows.removeAt(idx);
      if (_activeRowIdx == idx) {
        _activeRowIdx = null;
      } else if (_activeRowIdx != null && _activeRowIdx! > idx) {
        _activeRowIdx = _activeRowIdx! - 1;
      }
    });
  }

  List<VoutCalPoint>? _parseDraftPoints() {
    final pts = <VoutCalPoint>[];
    for (var i = 0; i < _rows.length; i++) {
      final dV = double.tryParse(_rows[i].dacCtrl.text.trim());
      final vV = double.tryParse(_rows[i].voutCtrl.text.trim());
      if (dV == null || vV == null) return null;
      pts.add(
        VoutCalPoint(
          idx: i,
          count: _rows.length,
          voutMv: (vV * 1000.0).round(),
          dac01Mv: (dV * 10000.0).round(),
          adcRaw: _rows[i].adcRaw,
        ),
      );
    }
    pts.sort((a, b) => a.voutMv.compareTo(b.voutMv));
    return [
      for (var i = 0; i < pts.length; i++)
        VoutCalPoint(
          idx: i,
          count: pts.length,
          voutMv: pts[i].voutMv,
          dac01Mv: pts[i].dac01Mv,
          adcRaw: pts[i].adcRaw,
        ),
    ];
  }

  Future<void> _readFromDevice({bool silent = false}) async {
    if (!ref.read(connectionProvider).status.connected) {
      if (!silent) showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    final session = ref.read(powerSessionProvider);
    setState(() => _busy = true);
    try {
      final pts = await session.readAllVoutCalPoints();
      if (!mounted) return;
      setState(() {
        _deviceActiveCount = pts.length;
        _deviceAdcCalActive = pts.isNotEmpty && pts.every((p) => p.adcRaw > 0);
        if (pts.isNotEmpty) {
          for (final r in _rows) {
            r.dispose();
          }
          _rows.clear();
          for (final p in pts) {
            _rows.add(
              _LutRowDraft(dacV: p.dacV, voutV: p.voutV, adcRaw: p.adcRaw),
            );
          }
          _activeRowIdx = null;
        }
      });
      if (!silent) {
        showAppToast(
          context,
          pts.isEmpty
              ? '下位机当前未启用多点校准表（使用理论公式）'
              : '已从下位机读取 ${pts.length} 点分段校准表',
        );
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

  Future<void> _outputRawPoint(int idx) async {
    if (!ref.read(connectionProvider).status.connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    final dacV = double.tryParse(_rows[idx].dacCtrl.text.trim());
    if (dacV == null || dacV < 0 || dacV > 2.5) {
      showAppToast(
        context,
        '第 ${idx + 1} 挡 DAC_CV 必须在 0 ~ 2.5 V 之间',
        isError: true,
      );
      return;
    }
    final session = ref.read(powerSessionProvider);
    setState(() => _busy = true);
    try {
      if (!_rawResetDone) {
        await session.paramSet(kParamDacCvGain, 10000);
        await session.paramSet(kParamDacCvOffset, 0);
        _rawResetDone = true;
      }
      await session.setDac(cv: dacV);
      await Future.delayed(const Duration(milliseconds: 800));
      final adc = await session.waitNextAdcRaw();
      final liveRaw =
          adc?.vout ?? ref.read(telemetryProvider.notifier).latestAdcRaw.vout;
      if (!mounted) return;
      setState(() {
        _activeRowIdx = idx;
        if (liveRaw != null && liveRaw > 0) {
          _rows[idx].adcRaw = liveRaw;
        }
      });
      final adcText = (liveRaw != null && liveRaw > 0) ? '$liveRaw' : '--';
      showAppToast(
        context,
        '第 ${idx + 1} 挡已输出 DAC=${dacV.toStringAsFixed(4)}V（ADC=$adcText），请填入万用表读数',
      );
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

  Future<void> _recaptureRowAdc(int idx) async {
    if (!ref.read(connectionProvider).status.connected) return;
    final session = ref.read(powerSessionProvider);
    setState(() => _busy = true);
    try {
      final adc = await session.waitNextAdcRaw();
      final liveRaw = adc?.vout;
      if (!mounted) return;
      if (liveRaw != null && liveRaw > 0) {
        setState(() => _rows[idx].adcRaw = liveRaw);
        showAppToast(context, '第 ${idx + 1} 挡已更新 ADC = $liveRaw');
      } else {
        showAppToast(context, '未读取到有效 ADC 原始值', isError: true);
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

  Future<void> _saveTableToFlash() async {
    if (!ref.read(connectionProvider).status.connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    final pts = _parseDraftPoints();
    if (pts == null) {
      showAppToast(context, '请先完整填写每一挡的 DAC_CV 与万用表实测电压', isError: true);
      return;
    }
    final check = validateVoutCalPoints(pts);
    if (!check.valid) {
      showAppToast(context, check.error ?? '校准表校验未通过', isError: true);
      return;
    }

    final session = ref.read(powerSessionProvider);
    setState(() => _busy = true);
    try {
      if (!ref.read(telemetryProvider).raw.isStandby) {
        await session.setPower(false);
        await Future.delayed(const Duration(milliseconds: 220));
      }

      for (final p in pts) {
        await session.setVoutCalPoint(
          idx: p.idx,
          count: p.count,
          voutMv: p.voutMv,
          dac01Mv: p.dac01Mv,
          adcRaw: p.adcRaw,
        );
        await Future.delayed(const Duration(milliseconds: 25));
      }

      await session.sysAction(kSysActSaveCalib);
      await Future.delayed(const Duration(milliseconds: 80));

      final readback = await session.readAllVoutCalPoints();
      if (!mounted) return;
      setState(() {
        _deviceActiveCount = readback.length;
        _deviceAdcCalActive =
            readback.isNotEmpty && readback.every((p) => p.adcRaw > 0);
        _rawResetDone = false;
        _activeRowIdx = null;
        for (final r in _rows) {
          r.dispose();
        }
        _rows.clear();
        for (final p in readback) {
          _rows.add(
            _LutRowDraft(dacV: p.dacV, voutV: p.voutV, adcRaw: p.adcRaw),
          );
        }
      });
      showAppToast(
        context,
        _deviceAdcCalActive
            ? '已写入并校验 ${readback.length} 点分段表（同步校准 DAC 输出 + ADC 电压采样）'
            : '已写入并校验 ${readback.length} 点分段表到 Flash（仅 DAC 输出）',
      );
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

  Future<void> _clearDeviceTable() async {
    if (!ref.read(connectionProvider).status.connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    if (!ref.read(telemetryProvider).raw.isStandby) {
      showAppToast(context, '请先关闭输出进入待机态再清除校准表', isError: true);
      return;
    }
    final session = ref.read(powerSessionProvider);
    setState(() => _busy = true);
    try {
      await session.clearVoutCalTable();
      await session.sysAction(kSysActSaveCalib);
      if (!mounted) return;
      setState(() {
        _deviceActiveCount = 0;
        _deviceAdcCalActive = false;
      });
      showAppToast(context, '已清除下位机分段校准表并保存到 Flash（回退理论公式）');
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

  Future<void> _outputSpotCheck(double targetV) async {
    if (!ref.read(connectionProvider).status.connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    final session = ref.read(powerSessionProvider);
    final v = double.parse(targetV.clamp(39.27, 77.00).toStringAsFixed(2));
    setState(() {
      _spotSliderV = v.clamp(39.3, 77.0);
      _spotSetCtrl.text = v.toStringAsFixed(2);
      _busy = true;
    });
    try {
      await session.setVi(vout: v);
      if (!mounted) return;
      setState(() {
        _spotTargetV = v;
        _spotMeasCtrl.clear();
      });
      showAppToast(context, '已按分段校准表下发目标电压 ${v.toStringAsFixed(2)} V');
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

  double? _rowSlope(int idx) {
    if (idx <= 0) return null;
    final d0 = double.tryParse(_rows[idx - 1].dacCtrl.text.trim());
    final v0 = double.tryParse(_rows[idx - 1].voutCtrl.text.trim());
    final d1 = double.tryParse(_rows[idx].dacCtrl.text.trim());
    final v1 = double.tryParse(_rows[idx].voutCtrl.text.trim());
    if (d0 == null || v0 == null || d1 == null || v1 == null) return null;
    final dd = d0 - d1;
    if (dd.abs() < 1e-6) return null;
    return (v1 - v0) / dd;
  }

  @override
  Widget build(BuildContext context) {
    final tel = ref.watch(telemetryProvider).raw;
    final connected =
        ref.watch(connectionProvider.select((c) => c.status.connected));
    final session = ref.read(powerSessionProvider);
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final isStandby = tel.isStandby;

    final parsedPts = _parseDraftPoints();
    final validation =
        parsedPts != null ? validateVoutCalPoints(parsedPts) : null;

    final spotMeas = double.tryParse(_spotMeasCtrl.text.trim());
    final spotErrMv = (_spotTargetV != null && spotMeas != null)
        ? (spotMeas - _spotTargetV!) * 1000.0
        : null;

    final tableCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '输出电压多点分段校准表 (VOUT LUT)',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface,
                        ),
                      ),
                      PrismBadge(
                        label: _deviceActiveCount >= 2
                            ? '已生效: $_deviceActiveCount点 (${_deviceAdcCalActive ? 'DAC+ADC' : '仅DAC'})'
                            : '下位机未建表 (理论公式)',
                        color: _deviceActiveCount >= 2
                            ? AppAccents.success(dark)
                            : cs.onSurfaceVariant,
                        mono: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '逐挡点「输出」调电压 → 填入万用表实测输出电压 → 校验通过后写入 Flash',
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  PrismButton(
                    label: isStandby ? '开启输出 ON' : '关闭输出 OFF',
                    glyph: isStandby ? AppGlyphs.power : AppGlyphs.powerOff,
                    variant: isStandby
                        ? PrismButtonVariant.success
                        : PrismButtonVariant.destructive,
                    height: 32,
                    fontSize: 11,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: (_busy || !connected)
                        ? null
                        : () async {
                            try {
                              await session.setPower(isStandby);
                            } catch (e) {
                              if (context.mounted) {
                                showAppToast(context, '$e', isError: true);
                              }
                            }
                          },
                  ),
                  PrismButton.tonal(
                    label: '读取下位机表',
                    glyph: AppGlyphs.download,
                    height: 32,
                    fontSize: 11,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed:
                        (_busy || !connected) ? null : () => _readFromDevice(),
                  ),
                  PrismButton.outline(
                    label: '推荐10挡',
                    glyph: AppGlyphs.wand,
                    height: 32,
                    fontSize: 11,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: _busy
                        ? null
                        : () => setState(() => _loadDefaultSchedule()),
                  ),
                  PrismButton.outline(
                    label: '加点',
                    glyph: AppGlyphs.add,
                    height: 32,
                    fontSize: 11,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: (_busy || _rows.length >= kVoutCalMaxPoints)
                        ? null
                        : _addRow,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 580;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!compact) ...[
                    PrismInsetBox(
                      radius: 10,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 26,
                            child: Text(
                              '#',
                              style: kMonoStyle.copyWith(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 88,
                            child: Text(
                              '原始 DAC_CV(V)',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 62,
                            child: Text(
                              '理论参考',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 64,
                            child: Text(
                              '触发',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '万用表实测 VOUT (V)',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 54,
                            child: Text(
                              'ADC',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 54,
                            child: Text(
                              '段斜率',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 28),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  for (var i = 0; i < _rows.length; i++)
                    compact
                        ? _buildCompactRow(i, connected, cs, dark)
                        : _buildRow(i, connected, cs, dark),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          PrismInsetBox(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            color: validation == null
                ? null
                : (validation.valid
                        ? AppAccents.success(dark)
                        : AppAccents.danger(dark))
                    .withValues(alpha: dark ? 0.16 : 0.09),
            borderColor: validation == null
                ? null
                : (validation.valid
                        ? AppAccents.success(dark)
                        : AppAccents.danger(dark))
                    .withValues(alpha: 0.38),
            child: Text(
              validation == null
                  ? '尚有未填实测电压的挡位（当前共 ${_rows.length} 挡，支持 2~$kVoutCalMaxPoints 挡）'
                  : validation.valid
                      ? '校验通过：共 ${parsedPts!.length} 点，严格单调且每段斜率均在合理区间 (9.0~21.0 V/V)'
                      : '校验未通过：${validation.error}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: validation == null
                    ? cs.onSurfaceVariant
                    : validation.valid
                        ? AppAccents.success(dark)
                        : AppAccents.danger(dark),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PrismButton(
                label: isStandby ? '写入校准表并存 Flash' : '自动关机并写入 Flash',
                glyph: AppGlyphs.save,
                height: 36,
                onPressed: (_busy ||
                        !connected ||
                        validation == null ||
                        !validation.valid)
                    ? null
                    : _saveTableToFlash,
              ),
              PrismButton.outline(
                label: '清除下位机表',
                glyph: AppGlyphs.trash,
                height: 36,
                onPressed: (_busy ||
                        !connected ||
                        !isStandby ||
                        _deviceActiveCount == 0)
                    ? null
                    : _clearDeviceTable,
              ),
            ],
          ),
        ],
      ),
    );

    final spotCheckCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '校准后非校准点抽测验证',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '保存 Flash 并重新开启输出后，下发任意中间电压点对比万用表实测误差',
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final v in _kSpotCheckVolts)
                PrismButton.tonal(
                  label: '${v.toStringAsFixed(1)}V',
                  height: 30,
                  fontSize: 11,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: (_busy || !connected)
                      ? null
                      : () => _outputSpotCheck(v),
                ),
              PrismButton.outline(
                label: '随机一点',
                glyph: AppGlyphs.shuffle,
                height: 30,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed: _busy
                    ? null
                    : () {
                        final steps = ((76.0 - 40.5) * 10).round();
                        final rv = double.parse(
                          (40.5 + _rng.nextInt(steps + 1) * 0.1)
                              .toStringAsFixed(2),
                        );
                        if (connected) {
                          _outputSpotCheck(rv);
                        } else {
                          setState(() {
                            _spotSliderV = rv.clamp(39.3, 77.0);
                            _spotSetCtrl.text = rv.toStringAsFixed(2);
                          });
                        }
                      },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '39.3V',
                style: kMonoStyle.copyWith(
                  fontSize: 10,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: PrismSlider(
                  min: 39.3,
                  max: 77.0,
                  divisions: 377,
                  value: _spotSliderV.clamp(39.3, 77.0),
                  label: '${_spotSliderV.toStringAsFixed(1)} V',
                  onChanged: _busy
                      ? null
                      : (v) {
                          final snapped = double.parse(v.toStringAsFixed(1));
                          setState(() {
                            _spotSliderV = snapped;
                            _spotSetCtrl.text = snapped.toStringAsFixed(2);
                          });
                        },
                  onChangeEnd: (_busy || !connected)
                      ? null
                      : (v) {
                          final snapped = double.parse(v.toStringAsFixed(1));
                          _outputSpotCheck(snapped);
                        },
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '77.0V',
                style: kMonoStyle.copyWith(
                  fontSize: 10,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                width: 98,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '目标电压 (V)',
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    PrismTextField(
                      controller: _spotSetCtrl,
                      height: 36,
                      radius: 10,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: _kDecimalFormatters,
                      hintText: '60.00',
                      suffixText: 'V',
                      style: kMonoStyle.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      onChanged: (txt) {
                        final v = double.tryParse(txt.trim());
                        if (v != null && v >= 39.3 && v <= 77.0) {
                          setState(() => _spotSliderV = v);
                        }
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              PrismButton.tonal(
                label: '下发验证',
                glyph: AppGlyphs.send,
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                onPressed: (_busy || !connected)
                    ? null
                    : () {
                        final v = double.tryParse(_spotSetCtrl.text.trim());
                        if (v == null || v < 39.27 || v > 77.00) {
                          showAppToast(
                            context,
                            '请输入 39.27 ~ 77.00 V',
                            isError: true,
                          );
                          return;
                        }
                        _outputSpotCheck(v);
                      },
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '万用表实测 (V)',
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    PrismTextField(
                      controller: _spotMeasCtrl,
                      height: 36,
                      radius: 10,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: _kDecimalFormatters,
                      hintText: '输入实测值，如 60.004',
                      suffixText: 'V',
                      style: kMonoStyle.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (spotErrMv != null) ...[
            const SizedBox(height: 10),
            PrismInsetBox(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: (spotErrMv.abs() <= 20
                      ? AppAccents.success(dark)
                      : spotErrMv.abs() <= 50
                          ? AppAccents.warning(dark)
                          : AppAccents.danger(dark))
                  .withValues(alpha: dark ? 0.16 : 0.1),
              child: Text(
                '目标 ${_spotTargetV!.toStringAsFixed(2)} V · 实测 ${spotMeas!.toStringAsFixed(3)} V · '
                '误差 ${spotErrMv >= 0 ? '+' : ''}${spotErrMv.toStringAsFixed(1)} mV '
                '(${(spotErrMv / (_spotTargetV! * 10.0)).abs().toStringAsFixed(3)}%)',
                style: kMonoStyle.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: spotErrMv.abs() <= 20
                      ? AppAccents.success(dark)
                      : spotErrMv.abs() <= 50
                          ? AppAccents.warning(dark)
                          : AppAccents.danger(dark),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            '当前实时参考：VOUT=${tel.vout?.toStringAsFixed(2) ?? '--.--'} V · '
            'IOUT=${tel.iout?.toStringAsFixed(2) ?? '--.--'} A · '
            'DAC_CV=${tel.dacCv?.toStringAsFixed(4) ?? '-.----'} V · 状态=${tel.state}',
            style: kMonoStyle.copyWith(
              fontSize: 11,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );

    if (widget.isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 7,
            child: ListView(children: [tableCard]),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: ListView(children: [spotCheckCard]),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tableCard,
        const SizedBox(height: 12),
        spotCheckCard,
      ],
    );
  }

  Widget _buildRow(int i, bool connected, ColorScheme cs, bool dark) {
    final row = _rows[i];
    final isActive = _activeRowIdx == i;
    final dacV = double.tryParse(row.dacCtrl.text.trim());
    final theoryV = dacV != null ? (79.603 - 16.1323 * dacV) : null;
    final slope = _rowSlope(i);
    final slopeOk = slope != null && slope >= 9.0 && slope <= 21.0;
    final okColor = AppAccents.success(dark);
    final errColor = AppAccents.danger(dark);

    return PrismInsetBox(
      margin: const EdgeInsets.only(bottom: 6),
      radius: 10,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      color: isActive ? okColor.withValues(alpha: dark ? 0.14 : 0.08) : null,
      borderColor: isActive ? okColor.withValues(alpha: 0.45) : null,
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Text(
              '${i + 1}',
              style: kMonoStyle.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
          ),
          SizedBox(
            width: 88,
            child: PrismTextField(
              controller: row.dacCtrl,
              height: 32,
              radius: 8,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _kDecimalFormatters,
              textAlign: TextAlign.center,
              hintText: '0~2.5',
              style: kMonoStyle.copyWith(fontSize: 12),
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 62,
            child: Text(
              theoryV != null ? '${theoryV.toStringAsFixed(2)}V' : '--',
              style: kMonoStyle.copyWith(
                fontSize: 11,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 64,
            child: PrismButton.tonal(
              label: '输出',
              height: 30,
              fontSize: 11,
              expand: true,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              onPressed:
                  (_busy || !connected) ? null : () => _outputRawPoint(i),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: PrismTextField(
              controller: row.voutCtrl,
              height: 32,
              radius: 8,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _kDecimalFormatters,
              hintText: theoryV != null
                  ? '填入实测值 (约 ${theoryV.toStringAsFixed(2)})'
                  : '填入万用表实测值',
              suffixText: 'V',
              style: kMonoStyle.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              onChanged: (_) {
                if (isActive) {
                  final liveRaw =
                      ref.read(telemetryProvider.notifier).latestAdcRaw.vout ??
                          ref.read(telemetryProvider).adcRaw.vout;
                  if (liveRaw != null && liveRaw > 0) {
                    row.adcRaw = liveRaw;
                  }
                }
                setState(() {});
              },
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 54,
            child: Tooltip(
              message: isActive ? '点击重新采集当前稳定 ADC 原始值' : '请先点击本行「输出」再重采',
              child: PressRegion(
                onTap: (_busy || !connected || !isActive)
                    ? null
                    : () => _recaptureRowAdc(i),
                shape: AppShape.xs,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 4,
                  ),
                  child: Text(
                    row.adcRaw > 0 ? '${row.adcRaw}' : '--',
                    textAlign: TextAlign.right,
                    style: kMonoStyle.copyWith(
                      fontSize: 11,
                      decoration: isActive ? TextDecoration.underline : null,
                      color: row.adcRaw > 0 ? cs.primary : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 54,
            child: Text(
              slope != null ? slope.toStringAsFixed(2) : '--',
              textAlign: TextAlign.right,
              style: kMonoStyle.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: slope == null
                    ? cs.onSurfaceVariant
                    : slopeOk
                        ? okColor
                        : errColor,
              ),
            ),
          ),
          PrismIconBtn(
            glyph: AppGlyphs.trash,
            size: 26,
            iconSize: 13,
            tooltip: '删除此挡位',
            onPressed:
                (_busy || _rows.length <= 2) ? null : () => _removeRow(i),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactRow(int i, bool connected, ColorScheme cs, bool dark) {
    final row = _rows[i];
    final isActive = _activeRowIdx == i;
    final dacV = double.tryParse(row.dacCtrl.text.trim());
    final theoryV = dacV != null ? (79.603 - 16.1323 * dacV) : null;
    final slope = _rowSlope(i);
    final slopeOk = slope != null && slope >= 9.0 && slope <= 21.0;
    final okColor = AppAccents.success(dark);
    final errColor = AppAccents.danger(dark);

    return PrismInsetBox(
      margin: const EdgeInsets.only(bottom: 8),
      radius: 12,
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      color: isActive ? okColor.withValues(alpha: dark ? 0.14 : 0.08) : null,
      borderColor: isActive ? okColor.withValues(alpha: 0.45) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '#${i + 1}',
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface,
                      ),
                    ),
                    Text(
                      theoryV != null
                          ? '参考 ${theoryV.toStringAsFixed(2)}V'
                          : '参考 --',
                      style: kMonoStyle.copyWith(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    PressRegion(
                      onTap: (_busy || !connected || !isActive)
                          ? null
                          : () => _recaptureRowAdc(i),
                      shape: AppShape.xs,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          'ADC:${row.adcRaw > 0 ? row.adcRaw : '--'}',
                          style: kMonoStyle.copyWith(
                            fontSize: 11,
                            decoration:
                                isActive ? TextDecoration.underline : null,
                            color: row.adcRaw > 0
                                ? cs.primary
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    if (slope != null)
                      Text(
                        '斜率 ${slope.toStringAsFixed(2)}',
                        style: kMonoStyle.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: slopeOk ? okColor : errColor,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              PrismIconBtn(
                glyph: AppGlyphs.trash,
                size: 24,
                iconSize: 13,
                tooltip: '删除此挡位',
                onPressed:
                    (_busy || _rows.length <= 2) ? null : () => _removeRow(i),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              SizedBox(
                width: 82,
                child: PrismTextField(
                  controller: row.dacCtrl,
                  height: 34,
                  radius: 9,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: _kDecimalFormatters,
                  textAlign: TextAlign.center,
                  hintText: 'DAC',
                  style: kMonoStyle.copyWith(fontSize: 12),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 6),
              PrismButton.tonal(
                label: '输出',
                height: 34,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onPressed:
                    (_busy || !connected) ? null : () => _outputRawPoint(i),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: PrismTextField(
                  controller: row.voutCtrl,
                  height: 34,
                  radius: 9,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: _kDecimalFormatters,
                  hintText: theoryV != null
                      ? '实测 (约 ${theoryV.toStringAsFixed(2)})'
                      : '填入实测值',
                  suffixText: 'V',
                  style: kMonoStyle.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  onChanged: (_) {
                    if (isActive) {
                      final liveRaw = ref
                              .read(telemetryProvider.notifier)
                              .latestAdcRaw
                              .vout ??
                          ref.read(telemetryProvider).adcRaw.vout;
                      if (liveRaw != null && liveRaw > 0) {
                        row.adcRaw = liveRaw;
                      }
                    }
                    setState(() {});
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
