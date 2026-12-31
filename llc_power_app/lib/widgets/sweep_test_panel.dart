import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' hide LineChart;

import '../core/protocol.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../ui/app_glyphs.dart';
import 'prism_components.dart';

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
      await ref.read(sweepProvider.notifier).startSweep(
            SweepConfig(
              channel: _channel,
              startV: s,
              stopV: e,
              stepV: st,
              settleMs: sm,
              samplesPerPoint: sp,
              thresholdMv: th,
            ),
          );
    } catch (err) {
      if (mounted) {
        showAppToast(
          context,
          err.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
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
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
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

    final vColor = AppAccents.voltage(dark);
    final iColor = AppAccents.current(dark);
    final okColor = AppAccents.success(dark);
    final errColor = AppAccents.danger(dark);
    final warnColor = AppAccents.warning(dark);
    final th =
        sweep.config?.thresholdMv ?? (double.tryParse(_threshCtrl.text) ?? 5.0);

    final configCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '扫点测试参数',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              Text(
                '预计 ${_estimatePoints()} 点',
                style: kMonoStyle.copyWith(
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (!isStandby) ...[
            const SizedBox(height: 8),
            PrismInsetBox(
              color: warnColor.withValues(alpha: dark ? 0.18 : 0.12),
              borderColor: warnColor.withValues(alpha: 0.35),
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  GlyphIcon(AppGlyphs.warning, size: 15, color: warnColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '请先关闭主输出进入 STANDBY 待机态再启动扫点。',
                      style: TextStyle(fontSize: 11, color: warnColor),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          PrismSegmentBar<String>(
            height: 34,
            fontSize: 11.5,
            segments: const [
              ('cv', 'DAC_CV'),
              ('cc', 'DAC_CC'),
              ('both', 'CV + CC'),
            ],
            value: _channel,
            onChanged: running ? null : (v) => setState(() => _channel = v),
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
              _NumField(
                '起始 (V)',
                _startCtrl,
                enabled: !running,
                onChanged: () => setState(() {}),
              ),
              _NumField(
                '终止 (V)',
                _stopCtrl,
                enabled: !running,
                onChanged: () => setState(() {}),
              ),
              _NumField(
                '步进 (V)',
                _stepCtrl,
                enabled: !running,
                onChanged: () => setState(() {}),
              ),
              _NumField('稳定 (ms)', _settleCtrl, enabled: !running, isInt: true),
              _NumField('采样次数', _samplesCtrl, enabled: !running, isInt: true),
              _NumField(
                '阈值 (±mV)',
                _threshCtrl,
                enabled: !running,
                onChanged: () => setState(() {}),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: !running
                    ? PrismButton(
                        label: '开始自动扫点测试',
                        glyph: AppGlyphs.play,
                        height: 38,
                        expand: true,
                        onPressed:
                            (!connected || !isStandby) ? null : _handleStart,
                      )
                    : PrismButton.destructive(
                        label: '停止测试 (${sweep.progress}/${sweep.total})',
                        glyph: AppGlyphs.stop,
                        height: 38,
                        expand: true,
                        onPressed: () {
                          ref.read(sweepProvider.notifier).stopSweep();
                          showAppToast(context, '已发送中止测试指令');
                        },
                      ),
              ),
              const SizedBox(width: 8),
              PrismButton.tonal(
                label: 'CSV',
                glyph: AppGlyphs.download,
                height: 38,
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
                            showAppToast(context, '导出失败: $e', isError: true);
                          }
                        }
                      },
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
                      fontSize: 11,
                      color: cs.onSurfaceVariant,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${sweep.progress}/${sweep.total} (${(pct * 100).round()}%)',
                  style: kMonoStyle.copyWith(
                    fontSize: 11,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            PrismProgressBar(value: pct, height: 7),
          ],
        ],
      ),
    );

    final summaryCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '测试统计汇总',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              if (summary != null)
                PrismBadge(
                  label:
                      '${summary.passed ? 'PASS 合格' : 'FAIL 超差'} (${summary.passCount}/${summary.count})',
                  color: summary.passed ? okColor : errColor,
                  mono: true,
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (summary != null)
            Row(
              children: [
                Expanded(
                  child: PrismInsetBox(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '最大偏差',
                          style: TextStyle(
                            fontSize: 10,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${summary.maxErrMv >= 0 ? '+' : ''}${summary.maxErrMv.toStringAsFixed(2)} mV',
                          style: kMonoStyle.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: cs.onSurface,
                          ),
                        ),
                        Text(
                          '${summary.maxErrCh.toUpperCase()} @ ${summary.maxErrAtV.toStringAsFixed(2)}V',
                          style: kMonoStyle.copyWith(
                            fontSize: 10,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PrismInsetBox(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '平均绝对偏差 / RMSE',
                          style: TextStyle(
                            fontSize: 10,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${summary.avgAbsErrMv.toStringAsFixed(2)} / ${summary.rmseMv.toStringAsFixed(2)} mV',
                          style: kMonoStyle.copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: cs.onSurface,
                          ),
                        ),
                        Text(
                          '判定阈值 ±${summary.thresholdMv.toStringAsFixed(1)} mV',
                          style: kMonoStyle.copyWith(
                            fontSize: 10,
                            color: cs.onSurfaceVariant,
                          ),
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
    );

    final chartCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _chartMode == 'err' ? '全量程偏差曲线 (mV)' : '设定值 vs ADC 回采曲线 (V)',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface,
                  ),
                ),
              ),
              SizedBox(
                width: 124,
                child: PrismSegmentBar<String>(
                  height: 30,
                  fontSize: 11,
                  segments: const [
                    ('err', '偏差'),
                    ('curve', '线性'),
                  ],
                  value: _chartMode,
                  onChanged: (v) => setState(() => _chartMode = v),
                ),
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
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  )
                : _buildChart(cvPts, ccPts, th, vColor, iColor, errColor, cs),
          ),
        ],
      ),
    );

    final recCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  GlyphIcon(AppGlyphs.sparkles, size: 16, color: cs.primary),
                  const SizedBox(width: 6),
                  Text(
                    '推荐修正参数',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface,
                    ),
                  ),
                ],
              ),
              Text(
                '仅建议 · 不自动写入',
                style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
              ),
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
              PrismInsetBox(
                margin: const EdgeInsets.only(bottom: 8),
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
                        PrismButton.ghost(
                          label: '复制',
                          glyph: Glyphs.copy,
                          height: 26,
                          fontSize: 11,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          onPressed: () {
                            final txt =
                                'DAC_${rec.channel.toUpperCase()} Gain=${rec.recGain}, Offset=${rec.recOffset}';
                            Clipboard.setData(ClipboardData(text: txt));
                            showAppToast(context, '已复制: $txt');
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Gain: ${rec.recGain} (${rec.deltaGain >= 0 ? '+' : ''}${rec.deltaGain})\n当前: ${rec.curGain}',
                            style: kMonoStyle.copyWith(
                              fontSize: 11,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            'Offset: ${rec.recOffset} (${rec.deltaOffset >= 0 ? '+' : ''}${rec.deltaOffset})\n当前: ${rec.curOffset}',
                            style: kMonoStyle.copyWith(
                              fontSize: 11,
                              color: cs.onSurface,
                            ),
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
                          style: TextStyle(fontSize: 10, color: errColor),
                        ),
                      ),
                  ],
                ),
              ),
        ],
      ),
    );

    final tableCard = PrismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '逐点测试明细 (${results.length})',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          if (results.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  '等待测试数据...',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _buildResultTable(results, vColor, iColor, errColor, cs),
            ),
        ],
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

  Widget _buildResultTable(
    List<SweepPoint> results,
    Color vColor,
    Color iColor,
    Color errColor,
    ColorScheme cs,
  ) {
    final headerStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      color: cs.onSurfaceVariant,
    );
    return Table(
      defaultColumnWidth: const IntrinsicColumnWidth(),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: cs.onSurface.withValues(alpha: 0.12),
                width: 0.8,
              ),
            ),
          ),
          children: [
            _cell('#', headerStyle),
            _cell('通道', headerStyle),
            _cell('设定(V)', headerStyle, align: TextAlign.right),
            _cell('ADC', headerStyle, align: TextAlign.right),
            _cell('回采(mV)', headerStyle, align: TextAlign.right),
            _cell('偏差(mV)', headerStyle, align: TextAlign.right),
            _cell('判定', headerStyle, align: TextAlign.center),
          ],
        ),
        for (final r in results)
          TableRow(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: cs.onSurface.withValues(alpha: 0.06),
                  width: 0.6,
                ),
              ),
            ),
            children: [
              _cell('${r.idx}', kMonoStyle.copyWith(fontSize: 11, color: cs.onSurface)),
              _cell(
                r.channel.toUpperCase(),
                kMonoStyle.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: r.channel == 'cv' ? vColor : iColor,
                ),
              ),
              _cell(
                r.setV.toStringAsFixed(4),
                kMonoStyle.copyWith(fontSize: 11, color: cs.onSurface),
                align: TextAlign.right,
              ),
              _cell(
                r.adcRaw.toStringAsFixed(1),
                kMonoStyle.copyWith(fontSize: 11, color: cs.onSurface),
                align: TextAlign.right,
              ),
              _cell(
                r.measMv.toStringAsFixed(1),
                kMonoStyle.copyWith(fontSize: 11, color: cs.onSurface),
                align: TextAlign.right,
              ),
              _cell(
                '${r.errMv >= 0 ? '+' : ''}${r.errMv.toStringAsFixed(2)}',
                kMonoStyle.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: r.passed ? vColor : errColor,
                ),
                align: TextAlign.right,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Center(
                  child: PrismBadge(
                    label: r.passed ? 'PASS' : 'FAIL',
                    color: r.passed ? vColor : errColor,
                    fontSize: 9.5,
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _cell(String text, TextStyle style, {TextAlign align = TextAlign.left}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Text(text, style: style, textAlign: align),
    );
  }

  Widget _buildChart(
    List<SweepPoint> cvPts,
    List<SweepPoint> ccPts,
    double th,
    Color vColor,
    Color iColor,
    Color errColor,
    ColorScheme cs,
  ) {
    final bars = <LineChartBarData>[];
    final extraLines = <HorizontalLine>[];

    if (_chartMode == 'err') {
      extraLines.addAll([
        HorizontalLine(
          y: th,
          color: errColor,
          strokeWidth: 1.2,
          dashArray: [5, 4],
          label: HorizontalLineLabel(
            show: true,
            labelResolver: (_) => '+${th.toStringAsFixed(1)}mV',
            style: TextStyle(color: errColor, fontSize: 10),
          ),
        ),
        HorizontalLine(
          y: -th,
          color: errColor,
          strokeWidth: 1.2,
          dashArray: [5, 4],
          label: HorizontalLineLabel(
            show: true,
            labelResolver: (_) => '-${th.toStringAsFixed(1)}mV',
            style: TextStyle(color: errColor, fontSize: 10),
          ),
        ),
        HorizontalLine(
          y: 0,
          color: cs.onSurface.withValues(alpha: 0.2),
          strokeWidth: 1,
        ),
      ]);

      if (cvPts.isNotEmpty) {
        bars.add(
          LineChartBarData(
            spots: cvPts.map((p) => FlSpot(p.setV, p.errMv)).toList(),
            color: vColor,
            barWidth: 2.2,
            dotData: const FlDotData(show: true),
          ),
        );
      }
      if (ccPts.isNotEmpty) {
        bars.add(
          LineChartBarData(
            spots: ccPts.map((p) => FlSpot(p.setV, p.errMv)).toList(),
            color: iColor,
            barWidth: 2.2,
            dotData: const FlDotData(show: true),
          ),
        );
      }
    } else {
      final allX = [
        ...cvPts.map((e) => e.setV),
        ...ccPts.map((e) => e.setV),
      ];
      if (allX.isNotEmpty) {
        final minX = allX.reduce(math.min);
        final maxX = allX.reduce(math.max);
        bars.add(
          LineChartBarData(
            spots: [FlSpot(minX, minX), FlSpot(maxX, maxX)],
            color: cs.outline,
            barWidth: 1.2,
            dashArray: [5, 4],
            dotData: const FlDotData(show: false),
          ),
        );
      }
      if (cvPts.isNotEmpty) {
        bars.add(
          LineChartBarData(
            spots: cvPts.map((p) => FlSpot(p.setV, p.measMv / 1000.0)).toList(),
            color: vColor,
            barWidth: 2.2,
            dotData: const FlDotData(show: true),
          ),
        );
      }
      if (ccPts.isNotEmpty) {
        bars.add(
          LineChartBarData(
            spots: ccPts.map((p) => FlSpot(p.setV, p.measMv / 1000.0)).toList(),
            color: iColor,
            barWidth: 2.2,
            dotData: const FlDotData(show: true),
          ),
        );
      }
    }

    return LineChart(
      LineChartData(
        lineBarsData: bars,
        extraLinesData: ExtraLinesData(horizontalLines: extraLines),
        gridData: FlGridData(
          show: true,
          getDrawingHorizontalLine: (_) => FlLine(
            color: cs.onSurface.withValues(alpha: 0.1),
            strokeWidth: 1,
          ),
          getDrawingVerticalLine: (_) => FlLine(
            color: cs.onSurface.withValues(alpha: 0.1),
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(
          show: true,
          border: Border.all(color: cs.onSurface.withValues(alpha: 0.16)),
        ),
        titlesData: FlTitlesData(
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(
            axisNameWidget: Text(
              '设定 (V)',
              style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
            ),
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              getTitlesWidget: (v, _) => Text(
                v.toStringAsFixed(1),
                style: kMonoStyle.copyWith(
                  fontSize: 9,
                  color: cs.onSurfaceVariant,
                ),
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
                  fontSize: 9,
                  color: cs.onSurfaceVariant,
                ),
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
    final cs = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 3),
        Expanded(
          child: PrismTextField(
            controller: controller,
            enabled: enabled,
            height: 34,
            radius: 10,
            keyboardType: TextInputType.numberWithOptions(decimal: !isInt),
            textAlign: TextAlign.right,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            style: kMonoStyle.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
            onChanged: (_) => onChanged?.call(),
          ),
        ),
      ],
    );
  }
}
