import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';

class SweepTestPanel extends ConsumerStatefulWidget {
  final bool isDesktop;

  const SweepTestPanel({super.key, this.isDesktop = false});

  @override
  ConsumerState<SweepTestPanel> createState() => _SweepTestPanelState();
}

class _SweepTestPanelState extends ConsumerState<SweepTestPanel> {
  String _channel = 'cv'; // cv | cc | both
  final _startCtrl = TextEditingController(text: '0.10');
  final _stopCtrl = TextEditingController(text: '2.40');
  final _stepCtrl = TextEditingController(text: '0.10');
  final _settleCtrl = TextEditingController(text: '260');
  final _samplesCtrl = TextEditingController(text: '3');
  final _threshCtrl = TextEditingController(text: '5.0');

  String _chartMode = 'err'; // err | curve

  @override
  void dispose() {
    _startCtrl.dispose();
    _stopCtrl.dispose();
    _stepCtrl.dispose();
    _settleCtrl.dispose();
    _samplesCtrl.dispose();
    _threshCtrl.dispose();
    super.dispose();
  }

  int _estimatePoints() {
    final s = double.tryParse(_startCtrl.text);
    final e = double.tryParse(_stopCtrl.text);
    final st = double.tryParse(_stepCtrl.text);
    if (s == null || e == null || st == null || st <= 0 || e <= s) return 0;
    final perCh = math.min(251, ((e - s + 1e-6) / st).floor() + 1);
    return _channel == 'both' ? perCh * 2 : perCh;
  }

  Future<void> _handleStart() async {
    if (!ref.read(connectionProvider).status.connected) {
      showAppToast(context, '请先连接设备', isError: true);
      return;
    }
    if (!ref.read(telemetryProvider).raw.isStandby) {
      showAppToast(context, '请先关闭主输出进入 STANDBY 待机态', isError: true);
      return;
    }
    final s = double.tryParse(_startCtrl.text);
    final e = double.tryParse(_stopCtrl.text);
    final st = double.tryParse(_stepCtrl.text);
    final sm = int.tryParse(_settleCtrl.text);
    final sp = int.tryParse(_samplesCtrl.text);
    final th = double.tryParse(_threshCtrl.text);
    if (s == null ||
        e == null ||
        st == null ||
        sm == null ||
        sp == null ||
        th == null) {
      showAppToast(context, '请输入合法的扫点参数', isError: true);
      return;
    }
    try {
      await ref.read(sweepProvider.notifier).startSweep(SweepConfig(
            channel: _channel,
            startV: s,
            stopV: e,
            stepV: st,
            settleMs: sm,
            samplesPerPoint: sp,
            thresholdMv: th,
          ));
    } catch (err) {
      if (mounted) {
        showAppToast(context, err.toString().replaceFirst('Exception: ', ''),
            isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sweep = ref.watch(sweepProvider);
    final connected = ref.watch(
      connectionProvider.select((c) => c.status.connected),
    );
    final isStandby = ref.watch(
      telemetryProvider.select((t) => t.raw.isStandby),
    );
    final paramValues = ref.watch(paramsProvider);
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final running = sweep.running;
    final results = sweep.results;
    final summary = sweep.summary;

    final pct = sweep.total > 0
        ? (sweep.progress / sweep.total).clamp(0.0, 1.0)
        : 0.0;

    final cvPts = results.where((r) => r.channel == 'cv').toList();
    final ccPts = results.where((r) => r.channel == 'cc').toList();
    final recommendations = <ChannelRecommendation>[];
    final cvRec = fitSweepRecommendation(
      points: cvPts,
      channel: 'cv',
      curGain: paramValues[kParamDacCvGain] ?? 10000,
      curOffset: paramValues[kParamDacCvOffset] ?? 0,
    );
    final ccRec = fitSweepRecommendation(
      points: ccPts,
      channel: 'cc',
      curGain: paramValues[kParamDacCcGain] ?? 10000,
      curOffset: paramValues[kParamDacCcOffset] ?? 0,
    );
    if (cvRec != null) recommendations.add(cvRec);
    if (ccRec != null) recommendations.add(ccRec);

    final vColor = dark ? const Color(0xFF34D399) : const Color(0xFF0F9D58);
    final iColor = dark ? const Color(0xFF60A5FA) : const Color(0xFF1A73E8);
    final th =
        sweep.config?.thresholdMv ?? (double.tryParse(_threshCtrl.text) ?? 5.0);

    final configCard = Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('扫点测试参数',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.bold)),
                    Text('预计 ${_estimatePoints()} 点',
                        style: kMonoStyle.copyWith(
                            fontSize: 11, color: cs.onSurfaceVariant)),
                  ],
                ),
                if (!isStandby) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.warning_amber,
                            size: 16, color: Colors.amber.shade800),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '请先关闭主输出进入 STANDBY 待机态再启动扫点。',
                            style: TextStyle(
                                fontSize: 11, color: Colors.amber.shade900),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                        value: 'cv',
                        label: Text('DAC_CV', style: TextStyle(fontSize: 12))),
                    ButtonSegment(
                        value: 'cc',
                        label: Text('DAC_CC', style: TextStyle(fontSize: 12))),
                    ButtonSegment(
                        value: 'both',
                        label: Text('CV + CC', style: TextStyle(fontSize: 12))),
                  ],
                  selected: {_channel},
                  onSelectionChanged: running
                      ? null
                      : (s) => setState(() => _channel = s.first),
                ),
                const SizedBox(height: 10),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.75,
                  children: [
                    _NumField('起始 (V)', _startCtrl, enabled: !running,
                        onChanged: () => setState(() {})),
                    _NumField('终止 (V)', _stopCtrl, enabled: !running,
                        onChanged: () => setState(() {})),
                    _NumField('步进 (V)', _stepCtrl, enabled: !running,
                        onChanged: () => setState(() {})),
                    _NumField('稳定 (ms)', _settleCtrl,
                        enabled: !running, isInt: true),
                    _NumField('采样次数', _samplesCtrl,
                        enabled: !running, isInt: true),
                    _NumField('阈值 (±mV)', _threshCtrl,
                        enabled: !running, onChanged: () => setState(() {})),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: !running
                          ? FilledButton.icon(
                              onPressed: (!connected || !isStandby)
                                  ? null
                                  : _handleStart,
                              icon: const Icon(Icons.play_arrow, size: 18),
                              label: const Text('开始自动扫点测试'),
                            )
                          : FilledButton.icon(
                              onPressed: () {
                                ref.read(sweepProvider.notifier).stopSweep();
                                showAppToast(context, '已发送中止测试指令');
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFE11D48),
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(Icons.stop, size: 18),
                              label: Text(
                                  '停止测试 (${sweep.progress}/${sweep.total})'),
                            ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: results.isEmpty
                          ? null
                          : () async {
                              try {
                                final csv = ref
                                    .read(sweepProvider.notifier)
                                    .exportSweepCsv();
                                final path = await ref
                                    .read(csvExportServiceProvider)
                                    .shareCsv('dac_adc_sweep.csv', csv);
                                ref
                                    .read(logsProvider.notifier)
                                    .addLog('CSV 已导出: $path', LogLevel.ok);
                                if (context.mounted) {
                                  showAppToast(context, '已导出 CSV: $path');
                                }
                              } catch (e) {
                                if (context.mounted) {
                                  showAppToast(context, '导出失败: $e',
                                      isError: true);
                                }
                              }
                            },
                      icon: const Icon(Icons.download, size: 16),
                      label: const Text('CSV', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                if (running || sweep.total > 0) ...[
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          running &&
                                  sweep.currentChannel != null &&
                                  sweep.currentSetV != null
                              ? '正在测 DAC_${sweep.currentChannel!.toUpperCase()} @ ${sweep.currentSetV!.toStringAsFixed(3)}V'
                              : (sweep.error ?? '扫点已完成'),
                          style: kMonoStyle.copyWith(
                              fontSize: 11, color: cs.onSurfaceVariant),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${sweep.progress}/${sweep.total} (${(pct * 100).round()}%)',
                        style: kMonoStyle.copyWith(
                            fontSize: 11, color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: pct,
                      minHeight: 7,
                    ),
                  ),
                ],
              ],
            ),
          ),
    );

    final summaryCard = Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('测试统计汇总',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.bold)),
                    if (summary != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: summary.passed
                              ? Colors.green.withValues(alpha: 0.16)
                              : Colors.red.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${summary.passed ? 'PASS 合格' : 'FAIL 超差'} (${summary.passCount}/${summary.count})',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: summary.passed
                                ? Colors.green.shade700
                                : Colors.red.shade600,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (summary != null)
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest
                                .withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('最大偏差',
                                  style: TextStyle(
                                      fontSize: 10,
                                      color: cs.onSurfaceVariant)),
                              const SizedBox(height: 2),
                              Text(
                                '${summary.maxErrMv >= 0 ? '+' : ''}${summary.maxErrMv.toStringAsFixed(2)} mV',
                                style: kMonoStyle.copyWith(
                                    fontSize: 15, fontWeight: FontWeight.bold),
                              ),
                              Text(
                                '${summary.maxErrCh.toUpperCase()} @ ${summary.maxErrAtV.toStringAsFixed(2)}V',
                                style: kMonoStyle.copyWith(
                                    fontSize: 10, color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest
                                .withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('平均绝对偏差 / RMSE',
                                  style: TextStyle(
                                      fontSize: 10,
                                      color: cs.onSurfaceVariant)),
                              const SizedBox(height: 2),
                              Text(
                                '${summary.avgAbsErrMv.toStringAsFixed(2)} / ${summary.rmseMv.toStringAsFixed(2)} mV',
                                style: kMonoStyle.copyWith(
                                    fontSize: 14, fontWeight: FontWeight.bold),
                              ),
                              Text(
                                '判定阈值 ±${summary.thresholdMv.toStringAsFixed(1)} mV',
                                style: kMonoStyle.copyWith(
                                    fontSize: 10, color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  Text(
                    '点击上方「开始自动扫点测试」，系统将自动步进下发 DAC 并等待 ADC 稳定后计算全量程偏差。',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
              ],
            ),
          ),
    );

    final chartCard = Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _chartMode == 'err'
                            ? '全量程偏差曲线 (mV)'
                            : '设定值 vs ADC 回采曲线 (V)',
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                    ),
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                          visualDensity: VisualDensity.compact),
                      segments: const [
                        ButtonSegment(
                            value: 'err',
                            label: Text('偏差', style: TextStyle(fontSize: 11))),
                        ButtonSegment(
                            value: 'curve',
                            label: Text('线性', style: TextStyle(fontSize: 11))),
                      ],
                      selected: {_chartMode},
                      onSelectionChanged: (s) =>
                          setState(() => _chartMode = s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 220,
                  child: results.isEmpty
                      ? Center(
                          child: Text(
                            '暂无扫点数据，开始测试后将实时绘制曲线...',
                            style: TextStyle(
                                fontSize: 12, color: cs.onSurfaceVariant),
                          ),
                        )
                      : _buildChart(cvPts, ccPts, th, vColor, iColor, cs),
                ),
              ],
            ),
          ),
    );

    final recCard = Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.auto_awesome, size: 16, color: cs.primary),
                        const SizedBox(width: 6),
                        const Text('推荐修正参数',
                            style: TextStyle(
                                fontSize: 14, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    Text('仅建议 · 不自动写入',
                        style: TextStyle(
                            fontSize: 10, color: cs.onSurfaceVariant)),
                  ],
                ),
                const SizedBox(height: 10),
                if (recommendations.isEmpty)
                  Text(
                    '扫点完成后将基于全量程偏差做最小二乘拟合，结合当前生效系数给出建议的 Gain / Offset 优化值。',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  )
                else
                  for (final rec in recommendations)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color:
                            cs.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'DAC_${rec.channel.toUpperCase()} 最小二乘建议',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: rec.channel == 'cv' ? vColor : iColor,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: () {
                                  final txt =
                                      'DAC_${rec.channel.toUpperCase()} Gain=${rec.recGain}, Offset=${rec.recOffset}';
                                  Clipboard.setData(ClipboardData(text: txt));
                                  showAppToast(context, '已复制: $txt');
                                },
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8),
                                ),
                                icon: const Icon(Icons.copy, size: 14),
                                label: const Text('复制',
                                    style: TextStyle(fontSize: 11)),
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Gain: ${rec.recGain} (${rec.deltaGain >= 0 ? '+' : ''}${rec.deltaGain})\n当前: ${rec.curGain}',
                                  style: kMonoStyle.copyWith(fontSize: 11),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  'Offset: ${rec.recOffset} (${rec.deltaOffset >= 0 ? '+' : ''}${rec.deltaOffset})\n当前: ${rec.curOffset}',
                                  style: kMonoStyle.copyWith(fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '残余斜率 ${rec.slopeErrPct >= 0 ? '+' : ''}${rec.slopeErrPct.toStringAsFixed(2)}% · '
                            '预估 RMSE ${rec.beforeRmseMv.toStringAsFixed(2)} → ${rec.estAfterRmseMv.toStringAsFixed(2)} mV',
                            style: kMonoStyle.copyWith(
                              fontSize: 11,
                              color: vColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (!rec.inRange)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                '建议值超出固件安全限幅 (Gain 8500~11500, Offset ±2000)，请核查硬件。',
                                style: TextStyle(
                                    fontSize: 10, color: Colors.red.shade600),
                              ),
                            ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
    );

    final tableCard = Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('逐点测试明细 (${results.length})',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (results.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text('等待测试数据...',
                          style: TextStyle(
                              fontSize: 12, color: cs.onSurfaceVariant)),
                    ),
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowHeight: 34,
                      dataRowMinHeight: 30,
                      dataRowMaxHeight: 34,
                      columnSpacing: 14,
                      columns: const [
                        DataColumn(label: Text('#')),
                        DataColumn(label: Text('通道')),
                        DataColumn(label: Text('设定(V)'), numeric: true),
                        DataColumn(label: Text('ADC'), numeric: true),
                        DataColumn(label: Text('回采(mV)'), numeric: true),
                        DataColumn(label: Text('偏差(mV)'), numeric: true),
                        DataColumn(label: Text('判定')),
                      ],
                      rows: results
                          .map(
                            (r) => DataRow(cells: [
                              DataCell(Text('${r.idx}',
                                  style: kMonoStyle.copyWith(fontSize: 11))),
                              DataCell(Text(
                                r.channel.toUpperCase(),
                                style: kMonoStyle.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: r.channel == 'cv' ? vColor : iColor,
                                ),
                              )),
                              DataCell(Text(r.setV.toStringAsFixed(4),
                                  style: kMonoStyle.copyWith(fontSize: 11))),
                              DataCell(Text(r.adcRaw.toStringAsFixed(1),
                                  style: kMonoStyle.copyWith(fontSize: 11))),
                              DataCell(Text(r.measMv.toStringAsFixed(1),
                                  style: kMonoStyle.copyWith(fontSize: 11))),
                              DataCell(Text(
                                '${r.errMv >= 0 ? '+' : ''}${r.errMv.toStringAsFixed(2)}',
                                style: kMonoStyle.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: r.passed ? vColor : Colors.red,
                                ),
                              )),
                              DataCell(Text(
                                r.passed ? 'PASS' : 'FAIL',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: r.passed ? vColor : Colors.red,
                                ),
                              )),
                            ]),
                          )
                          .toList(),
                    ),
                  ),
              ],
            ),
          ),
    );

    if (widget.isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 4,
            child: ListView(
              children: [
                configCard,
                const SizedBox(height: 12),
                summaryCard,
                const SizedBox(height: 12),
                recCard,
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 8,
            child: ListView(
              children: [
                chartCard,
                const SizedBox(height: 12),
                tableCard,
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        configCard,
        const SizedBox(height: 12),
        summaryCard,
        const SizedBox(height: 12),
        chartCard,
        const SizedBox(height: 12),
        recCard,
        const SizedBox(height: 12),
        tableCard,
      ],
    );
  }

  Widget _buildChart(
    List<SweepPoint> cvPts,
    List<SweepPoint> ccPts,
    double th,
    Color vColor,
    Color iColor,
    ColorScheme cs,
  ) {
    final bars = <LineChartBarData>[];
    final extraLines = <HorizontalLine>[];

    if (_chartMode == 'err') {
      extraLines.addAll([
        HorizontalLine(
          y: th,
          color: const Color(0xFFE11D48),
          strokeWidth: 1.2,
          dashArray: [5, 4],
          label: HorizontalLineLabel(
            show: true,
            labelResolver: (_) => '+${th.toStringAsFixed(1)}mV',
            style: const TextStyle(color: Color(0xFFE11D48), fontSize: 10),
          ),
        ),
        HorizontalLine(
          y: -th,
          color: const Color(0xFFE11D48),
          strokeWidth: 1.2,
          dashArray: [5, 4],
          label: HorizontalLineLabel(
            show: true,
            labelResolver: (_) => '-${th.toStringAsFixed(1)}mV',
            style: const TextStyle(color: Color(0xFFE11D48), fontSize: 10),
          ),
        ),
        HorizontalLine(
          y: 0,
          color: cs.outlineVariant,
          strokeWidth: 1,
        ),
      ]);

      if (cvPts.isNotEmpty) {
        bars.add(LineChartBarData(
          spots: cvPts.map((p) => FlSpot(p.setV, p.errMv)).toList(),
          color: vColor,
          barWidth: 2.2,
          dotData: const FlDotData(show: true),
        ));
      }
      if (ccPts.isNotEmpty) {
        bars.add(LineChartBarData(
          spots: ccPts.map((p) => FlSpot(p.setV, p.errMv)).toList(),
          color: iColor,
          barWidth: 2.2,
          dotData: const FlDotData(show: true),
        ));
      }
    } else {
      final allX = [
        ...cvPts.map((e) => e.setV),
        ...ccPts.map((e) => e.setV),
      ];
      if (allX.isNotEmpty) {
        final minX = allX.reduce(math.min);
        final maxX = allX.reduce(math.max);
        bars.add(LineChartBarData(
          spots: [FlSpot(minX, minX), FlSpot(maxX, maxX)],
          color: cs.outline,
          barWidth: 1.2,
          dashArray: [5, 4],
          dotData: const FlDotData(show: false),
        ));
      }
      if (cvPts.isNotEmpty) {
        bars.add(LineChartBarData(
          spots: cvPts.map((p) => FlSpot(p.setV, p.measMv / 1000.0)).toList(),
          color: vColor,
          barWidth: 2.2,
          dotData: const FlDotData(show: true),
        ));
      }
      if (ccPts.isNotEmpty) {
        bars.add(LineChartBarData(
          spots: ccPts.map((p) => FlSpot(p.setV, p.measMv / 1000.0)).toList(),
          color: iColor,
          barWidth: 2.2,
          dotData: const FlDotData(show: true),
        ));
      }
    }

    return LineChart(
      LineChartData(
        lineBarsData: bars,
        extraLinesData: ExtraLinesData(horizontalLines: extraLines),
        gridData: FlGridData(
          show: true,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: cs.outlineVariant.withValues(alpha: 0.35), strokeWidth: 1),
          getDrawingVerticalLine: (_) =>
              FlLine(color: cs.outlineVariant.withValues(alpha: 0.35), strokeWidth: 1),
        ),
        borderData: FlBorderData(
          show: true,
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
        ),
        titlesData: FlTitlesData(
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(
            axisNameWidget: Text('设定 (V)',
                style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              getTitlesWidget: (v, _) => Text(
                v.toStringAsFixed(1),
                style: kMonoStyle.copyWith(
                    fontSize: 9, color: cs.onSurfaceVariant),
              ),
            ),
          ),
          leftTitles: AxisTitles(
            axisNameWidget: Text(
              _chartMode == 'err' ? '偏差 (mV)' : '回采 (V)',
              style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
            ),
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 38,
              getTitlesWidget: (v, _) => Text(
                v.toStringAsFixed(1),
                style: kMonoStyle.copyWith(
                    fontSize: 9, color: cs.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NumField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final bool enabled;
  final bool isInt;
  final VoidCallback? onChanged;

  const _NumField(
    this.label,
    this.controller, {
    required this.enabled,
    this.isInt = false,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
        const SizedBox(height: 3),
        Expanded(
          child: TextField(
            controller: controller,
            enabled: enabled,
            keyboardType:
                TextInputType.numberWithOptions(decimal: !isInt),
            textAlign: TextAlign.right,
            style: kMonoStyle.copyWith(
                fontSize: 12, fontWeight: FontWeight.w600),
            onChanged: (_) => onChanged?.call(),
          ),
        ),
      ],
    );
  }
}
