import { useEffect, useMemo, useRef, useState } from 'react';
import * as echarts from 'echarts';
import {
  AlertTriangle,
  Check,
  CheckCircle2,
  Copy,
  Download,
  Play,
  Sparkles,
  Square,
  XCircle,
} from 'lucide-react';
import { api } from '../api';
import type { ConnectionStatus, SweepPoint, SweepState } from '../types';

interface Props {
  status: ConnectionStatus;
  isStandby: boolean;
  sweepState: SweepState;
  paramValues: Record<string, number>;
  dark: boolean;
  notify: (msg: string, type?: 'ok' | 'err') => void;
}

interface ChannelRecommendation {
  channel: 'cv' | 'cc';
  curGain: number;
  curOffset: number;
  recGain: number;
  recOffset: number;
  deltaGain: number;
  deltaOffset: number;
  slopeErrPct: number;
  beforeRmseMv: number;
  estAfterRmseMv: number;
  inRange: boolean;
}

function fitRecommendation(
  points: SweepPoint[],
  channel: 'cv' | 'cc',
  curGain: number,
  curOffset: number
): ChannelRecommendation | null {
  if (points.length < 2) return null;

  const n = points.length;
  let sumX = 0;
  let sumY = 0;
  for (const p of points) {
    sumX += p.set_mv;
    sumY += p.meas_mv;
  }
  const meanX = sumX / n;
  const meanY = sumY / n;

  let sxx = 0;
  let sxy = 0;
  for (const p of points) {
    const dx = p.set_mv - meanX;
    sxx += dx * dx;
    sxy += dx * (p.meas_mv - meanY);
  }
  if (sxx < 1e-6) return null;

  // Residual linear model: meas_mv ≈ a * set_mv + b
  const a = sxy / sxx;
  if (a <= 0.5 || a >= 1.5) return null;
  const b = meanY - a * meanX;

  // Compose with existing active (curGain, curOffset):
  // V_cmd = (g_cur / a) * V_target + (o_cur - g_cur * b / a)
  const gCur = curGain / 10000;
  const oCurMv = curOffset / 10;
  const gNew = gCur / a;
  const oNewMv = oCurMv - (gCur * b) / a;

  const recGain = Math.round(gNew * 10000);
  const recOffset = Math.round(oNewMv * 10);

  let sqBefore = 0;
  let sqAfter = 0;
  for (const p of points) {
    sqBefore += p.err_mv * p.err_mv;
    const residual = p.meas_mv - (a * p.set_mv + b);
    sqAfter += residual * residual;
  }

  return {
    channel,
    curGain,
    curOffset,
    recGain,
    recOffset,
    deltaGain: recGain - curGain,
    deltaOffset: recOffset - curOffset,
    slopeErrPct: (a - 1) * 100,
    beforeRmseMv: Math.sqrt(sqBefore / n),
    estAfterRmseMv: Math.sqrt(sqAfter / n),
    inRange: recGain >= 8500 && recGain <= 11500 && recOffset >= -2000 && recOffset <= 2000,
  };
}

export function SweepTestPanel({
  status,
  isStandby,
  sweepState,
  paramValues,
  dark,
  notify,
}: Props) {
  const [channel, setChannel] = useState<'cv' | 'cc' | 'both'>('cv');
  const [startV, setStartV] = useState('0.10');
  const [stopV, setStopV] = useState('2.40');
  const [stepV, setStepV] = useState('0.10');
  const [settleMs, setSettleMs] = useState('260');
  const [samples, setSamples] = useState('3');
  const [thresholdMv, setThresholdMv] = useState('5.0');
  const [chartMode, setChartMode] = useState<'err' | 'curve'>('err');
  const [copiedRec, setCopiedRec] = useState<string | null>(null);

  const chartBoxRef = useRef<HTMLDivElement | null>(null);
  const chartRef = useRef<echarts.ECharts | null>(null);

  const running = sweepState.running;
  const results = sweepState.results;
  const summary = sweepState.summary;

  const pct =
    sweepState.total > 0 ? Math.min(100, Math.round((sweepState.progress / sweepState.total) * 100)) : 0;

  // Estimate point count
  const estPoints = useMemo(() => {
    const s = parseFloat(startV);
    const e = parseFloat(stopV);
    const st = parseFloat(stepV);
    if (Number.isNaN(s) || Number.isNaN(e) || Number.isNaN(st) || st <= 0 || e <= s) return 0;
    const perCh = Math.min(251, Math.floor((e - s + 1e-6) / st) + 1);
    return channel === 'both' ? perCh * 2 : perCh;
  }, [startV, stopV, stepV, channel]);

  const recommendations = useMemo(() => {
    const list: ChannelRecommendation[] = [];
    const cvPts = results.filter((r) => r.channel === 'cv');
    const ccPts = results.filter((r) => r.channel === 'cc');
    const cvRec = fitRecommendation(
      cvPts,
      'cv',
      paramValues['6'] ?? 10106,
      paramValues['7'] ?? -16
    );
    const ccRec = fitRecommendation(
      ccPts,
      'cc',
      paramValues['8'] ?? 10106,
      paramValues['9'] ?? -16
    );
    if (cvRec) list.push(cvRec);
    if (ccRec) list.push(ccRec);
    return list;
  }, [results, paramValues]);

  const copyRec = async (rec: ChannelRecommendation) => {
    const txt = `DAC_${rec.channel.toUpperCase()} Gain=${rec.recGain}, Offset=${rec.recOffset}`;
    try {
      await navigator.clipboard.writeText(txt);
      setCopiedRec(rec.channel);
      notify(`已复制建议值: ${txt}`, 'ok');
      window.setTimeout(() => setCopiedRec(null), 1500);
    } catch {
      notify('复制失败', 'err');
    }
  };

  const handleStart = async () => {
    if (!status.connected) return notify('请先连接设备', 'err');
    if (!isStandby) return notify('请先关闭主输出进入 STANDBY 待机态', 'err');
    const s = parseFloat(startV);
    const e = parseFloat(stopV);
    const st = parseFloat(stepV);
    const sm = parseInt(settleMs, 10);
    const sp = parseInt(samples, 10);
    const th = parseFloat(thresholdMv);
    if ([s, e, st, sm, sp, th].some((x) => Number.isNaN(x))) {
      return notify('请输入合法的扫点参数', 'err');
    }
    try {
      await api.startSweep({
        channel,
        start_v: s,
        stop_v: e,
        step_v: st,
        settle_ms: sm,
        samples_per_point: sp,
        threshold_mv: th,
      });
    } catch (err) {
      notify(err instanceof Error ? err.message : String(err), 'err');
    }
  };

  const handleStop = async () => {
    try {
      await api.stopSweep();
      notify('已发送中止测试指令', 'ok');
    } catch (err) {
      notify(err instanceof Error ? err.message : String(err), 'err');
    }
  };

  // Init & resize ECharts instance
  useEffect(() => {
    const el = chartBoxRef.current;
    if (!el) return;
    const inst = echarts.init(el);
    chartRef.current = inst;
    const ro = new ResizeObserver(() => inst.resize());
    ro.observe(el);
    return () => {
      ro.disconnect();
      inst.dispose();
      chartRef.current = null;
    };
  }, []);

  // Update ECharts option whenever results / chartMode / theme change
  useEffect(() => {
    const inst = chartRef.current;
    if (!inst) return;

    const textColor = dark ? '#9aa2b1' : '#5c6470';
    const gridLine = dark ? 'rgba(227,230,236,0.10)' : 'rgba(25,28,32,0.08)';
    const cvPoints = results.filter((r) => r.channel === 'cv');
    const ccPoints = results.filter((r) => r.channel === 'cc');
    const th = sweepState.config?.threshold_mv ?? (parseFloat(thresholdMv) || 5.0);

    const series: echarts.SeriesOption[] = [];

    if (chartMode === 'err') {
      if (cvPoints.length > 0) {
        series.push({
          name: 'DAC_CV 偏差',
          type: 'line',
          smooth: 0.15,
          symbolSize: 6,
          data: cvPoints.map((p) => [p.set_v, p.err_mv]),
          itemStyle: { color: dark ? '#34D399' : '#0F9D58' },
          lineStyle: { width: 2 },
          markLine: {
            silent: true,
            symbol: 'none',
            lineStyle: { type: 'dashed', color: '#E11D48', width: 1.2 },
            label: { formatter: '{b}', fontSize: 10, color: '#E11D48' },
            data: [
              { yAxis: th, name: `+${th}mV` },
              { yAxis: -th, name: `-${th}mV` },
              { yAxis: 0, lineStyle: { type: 'solid', color: gridLine, width: 1 }, label: { show: false } },
            ],
          },
        });
      }
      if (ccPoints.length > 0) {
        series.push({
          name: 'DAC_CC 偏差',
          type: 'line',
          smooth: 0.15,
          symbolSize: 6,
          data: ccPoints.map((p) => [p.set_v, p.err_mv]),
          itemStyle: { color: dark ? '#60A5FA' : '#1A73E8' },
          lineStyle: { width: 2 },
          ...(cvPoints.length === 0
            ? {
                markLine: {
                  silent: true,
                  symbol: 'none',
                  lineStyle: { type: 'dashed', color: '#E11D48', width: 1.2 },
                  label: { formatter: '{b}', fontSize: 10, color: '#E11D48' },
                  data: [
                    { yAxis: th, name: `+${th}mV` },
                    { yAxis: -th, name: `-${th}mV` },
                  ],
                },
              }
            : {}),
        });
      }
    } else {
      // Ideal reference line + actual measured V
      if (results.length > 0) {
        const minX = Math.min(...results.map((r) => r.set_v));
        const maxX = Math.max(...results.map((r) => r.set_v));
        series.push({
          name: '理想直线',
          type: 'line',
          symbol: 'none',
          lineStyle: { type: 'dashed', width: 1.2, color: textColor },
          data: [
            [minX, minX],
            [maxX, maxX],
          ],
        });
      }
      if (cvPoints.length > 0) {
        series.push({
          name: 'DAC_CV 回采',
          type: 'line',
          symbolSize: 5,
          data: cvPoints.map((p) => [p.set_v, Number((p.meas_mv / 1000).toFixed(4))]),
          itemStyle: { color: dark ? '#34D399' : '#0F9D58' },
        });
      }
      if (ccPoints.length > 0) {
        series.push({
          name: 'DAC_CC 回采',
          type: 'line',
          symbolSize: 5,
          data: ccPoints.map((p) => [p.set_v, Number((p.meas_mv / 1000).toFixed(4))]),
          itemStyle: { color: dark ? '#60A5FA' : '#1A73E8' },
        });
      }
    }

    inst.setOption(
      {
        animation: false,
        grid: { left: 48, right: 48, top: 28, bottom: 32 },
        tooltip: {
          trigger: 'axis',
          backgroundColor: dark ? '#191c22' : '#ffffff',
          borderColor: gridLine,
          textStyle: { color: dark ? '#e3e6ec' : '#191c20', fontSize: 11 },
        },
        legend: {
          top: 0,
          right: 8,
          textStyle: { color: textColor, fontSize: 11 },
        },
        xAxis: {
          type: 'value',
          name: '设定 (V)',
          nameLocation: 'middle',
          nameGap: 20,
          nameTextStyle: { color: textColor, fontSize: 11 },
          axisLabel: { color: textColor, fontSize: 10 },
          splitLine: { lineStyle: { color: gridLine } },
        },
        yAxis: {
          type: 'value',
          name: chartMode === 'err' ? '偏差 (mV)' : '回采 (V)',
          nameTextStyle: { color: textColor, fontSize: 11 },
          axisLabel: { color: textColor, fontSize: 10 },
          splitLine: { lineStyle: { color: gridLine } },
        },
        series,
      },
      true
    );
  }, [results, chartMode, dark, sweepState.config, thresholdMv]);

  return (
    <div className="grid min-h-0 flex-1 grid-cols-12 gap-3.5">
      {/* ================= LEFT (4 cols): Sweep Config + Progress + Summary KPIs ================= */}
      <div className="col-span-12 flex min-h-0 flex-col gap-3.5 overflow-y-auto lg:col-span-4">
        {/* Config Card */}
        <div className="rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-3 flex items-center justify-between">
            <span className="text-sm font-bold text-[var(--md-text)]">扫点测试参数</span>
            <span className="font-mono-num text-[11px] text-[var(--md-text-muted)]">
              预计 {estPoints} 点
            </span>
          </div>

          {!isStandby && (
            <div className="mb-3 flex items-center gap-1.5 rounded-[12px] bg-amber-500/15 px-2.5 py-1.5 text-[11px] font-medium text-amber-700 dark:text-amber-300">
              <AlertTriangle className="h-3.5 w-3.5 shrink-0" />
              请先关闭主输出进入 STANDBY 待机态再启动扫点。
            </div>
          )}

          {/* Channel Selector */}
          <div className="mb-3">
            <div className="mb-1 text-[11px] text-[var(--md-text-muted)]">测试通道</div>
            <div className="grid grid-cols-3 rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
              {(
                [
                  ['cv', 'DAC_CV'],
                  ['cc', 'DAC_CC'],
                  ['both', 'CV + CC'],
                ] as const
              ).map(([k, label]) => (
                <button
                  key={k}
                  type="button"
                  disabled={running}
                  onClick={() => setChannel(k)}
                  className={`cursor-pointer rounded-full py-1 font-semibold transition disabled:opacity-50 ${
                    channel === k
                      ? 'bg-[var(--md-primary)] text-[var(--md-on-primary)]'
                      : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                  }`}
                >
                  {label}
                </button>
              ))}
            </div>
          </div>

          {/* Numeric Parameters Grid */}
          <div className="mb-3 grid grid-cols-3 gap-2 text-xs">
            <div>
              <div className="mb-1 text-[11px] text-[var(--md-text-muted)]">起始 (V)</div>
              <input
                type="text"
                inputMode="decimal"
                disabled={running}
                value={startV}
                onChange={(e) => setStartV(e.target.value)}
                className="h-8 w-full rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)] disabled:opacity-60"
              />
            </div>
            <div>
              <div className="mb-1 text-[11px] text-[var(--md-text-muted)]">终止 (V)</div>
              <input
                type="text"
                inputMode="decimal"
                disabled={running}
                value={stopV}
                onChange={(e) => setStopV(e.target.value)}
                className="h-8 w-full rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)] disabled:opacity-60"
              />
            </div>
            <div>
              <div className="mb-1 text-[11px] text-[var(--md-text-muted)]">步进 (V)</div>
              <input
                type="text"
                inputMode="decimal"
                disabled={running}
                value={stepV}
                onChange={(e) => setStepV(e.target.value)}
                className="h-8 w-full rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)] disabled:opacity-60"
              />
            </div>

            <div>
              <div className="mb-1 text-[11px] text-[var(--md-text-muted)]">稳定 (ms)</div>
              <input
                type="text"
                inputMode="numeric"
                disabled={running}
                value={settleMs}
                onChange={(e) => setSettleMs(e.target.value)}
                className="h-8 w-full rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)] disabled:opacity-60"
              />
            </div>
            <div>
              <div className="mb-1 text-[11px] text-[var(--md-text-muted)]">采样次数</div>
              <input
                type="text"
                inputMode="numeric"
                disabled={running}
                value={samples}
                onChange={(e) => setSamples(e.target.value)}
                className="h-8 w-full rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)] disabled:opacity-60"
              />
            </div>
            <div>
              <div className="mb-1 text-[11px] text-[var(--md-text-muted)]">阈值 (±mV)</div>
              <input
                type="text"
                inputMode="decimal"
                disabled={running}
                value={thresholdMv}
                onChange={(e) => setThresholdMv(e.target.value)}
                className="h-8 w-full rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)] disabled:opacity-60"
              />
            </div>
          </div>

          {/* Start / Stop Button */}
          <div className="flex items-center gap-2">
            {!running ? (
              <button
                type="button"
                disabled={!status.connected || !isStandby}
                onClick={() => void handleStart()}
                className="inline-flex h-9 flex-1 cursor-pointer items-center justify-center gap-1.5 rounded-full bg-[var(--md-primary)] text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 disabled:opacity-45"
              >
                <Play className="h-3.5 w-3.5" />
                开始自动扫点测试
              </button>
            ) : (
              <button
                type="button"
                onClick={() => void handleStop()}
                className="inline-flex h-9 flex-1 cursor-pointer items-center justify-center gap-1.5 rounded-full bg-rose-600 text-xs font-semibold text-white transition hover:bg-rose-500"
              >
                <Square className="h-3.5 w-3.5" />
                停止测试 ({sweepState.progress}/{sweepState.total})
              </button>
            )}
            <a
              href="/api/sweep/export"
              download="dac_adc_sweep.csv"
              className={`inline-flex h-9 shrink-0 items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-3 text-xs font-medium text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] ${
                results.length === 0 ? 'pointer-events-none opacity-45' : ''
              }`}
              title="导出测试结果 CSV"
            >
              <Download className="h-3.5 w-3.5" />
              CSV
            </a>
          </div>

          {/* Progress Bar */}
          {(running || sweepState.total > 0) && (
            <div className="mt-3">
              <div className="mb-1 flex items-center justify-between font-mono-num text-[11px] text-[var(--md-text-muted)]">
                <span>
                  {running && sweepState.current_channel && sweepState.current_set_v !== null
                    ? `正在测 DAC_${sweepState.current_channel.toUpperCase()} @ ${sweepState.current_set_v.toFixed(3)}V`
                    : sweepState.error
                      ? sweepState.error
                      : '扫点已完成'}
                </span>
                <span>
                  {sweepState.progress}/{sweepState.total} ({pct}%)
                </span>
              </div>
              <div className="h-2 overflow-hidden rounded-full bg-[var(--md-surface-container)]">
                <div
                  className="h-full rounded-full bg-[var(--md-primary)] transition-all duration-150"
                  style={{ width: `${pct}%` }}
                />
              </div>
            </div>
          )}
        </div>

        {/* Summary KPI Card */}
        <div className="rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-2.5 flex items-center justify-between">
            <span className="text-sm font-bold text-[var(--md-text)]">测试统计汇总</span>
            {summary && (
              <span
                className={`inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-xs font-bold ${
                  summary.passed
                    ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300'
                    : 'bg-rose-500/15 text-rose-600 dark:text-rose-400'
                }`}
              >
                {summary.passed ? (
                  <CheckCircle2 className="h-3.5 w-3.5" />
                ) : (
                  <XCircle className="h-3.5 w-3.5" />
                )}
                {summary.passed ? 'PASS 合格' : 'FAIL 超差'} ({summary.pass_count}/{summary.count})
              </span>
            )}
          </div>

          {summary ? (
            <div className="grid grid-cols-2 gap-2 font-mono-num">
              <div className="rounded-[14px] bg-[var(--md-surface-container)] p-2.5">
                <div className="text-[10px] text-[var(--md-text-muted)]">最大偏差</div>
                <div className="mt-0.5 text-sm font-bold text-[var(--md-text)]">
                  {summary.max_err_mv >= 0 ? '+' : ''}
                  {summary.max_err_mv.toFixed(2)} mV
                </div>
                <div className="text-[10px] text-[var(--md-text-muted)]">
                  {summary.max_err_ch.toUpperCase()} @ {summary.max_err_at_v.toFixed(2)}V
                </div>
              </div>
              <div className="rounded-[14px] bg-[var(--md-surface-container)] p-2.5">
                <div className="text-[10px] text-[var(--md-text-muted)]">平均绝对偏差 / RMSE</div>
                <div className="mt-0.5 text-sm font-bold text-[var(--md-text)]">
                  {summary.avg_abs_err_mv.toFixed(2)} / {summary.rmse_mv.toFixed(2)} mV
                </div>
                <div className="text-[10px] text-[var(--md-text-muted)]">
                  判定阈值 ±{summary.threshold_mv.toFixed(1)} mV
                </div>
              </div>
            </div>
          ) : (
            <div className="rounded-[14px] bg-[var(--md-surface-container)] p-3 text-xs text-[var(--md-text-muted)]">
              点击上方「开始自动扫点测试」，系统将自动步进下发 DAC 并等待 ADC 稳定后计算全量程偏差。
            </div>
          )}
        </div>

        {/* Recommended Correction Card (Read-Only Suggestion via Least-Squares Fit) */}
        <div className="rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-2.5 flex items-center justify-between">
            <span className="inline-flex items-center gap-1.5 text-sm font-bold text-[var(--md-text)]">
              <Sparkles className="h-4 w-4 text-[var(--md-primary)]" />
              推荐修正参数
            </span>
            <span className="rounded-full bg-[var(--md-surface-container)] px-2 py-0.5 text-[10px] font-medium text-[var(--md-text-muted)]">
              仅建议 · 不自动写入
            </span>
          </div>

          {recommendations.length > 0 ? (
            <div className="space-y-2">
              {recommendations.map((rec) => (
                <div
                  key={rec.channel}
                  className="rounded-[14px] bg-[var(--md-surface-container)] p-2.5 text-xs"
                >
                  <div className="mb-1.5 flex items-center justify-between">
                    <span
                      className={`font-bold ${
                        rec.channel === 'cv'
                          ? 'text-emerald-700 dark:text-emerald-400'
                          : 'text-blue-700 dark:text-blue-400'
                      }`}
                    >
                      DAC_{rec.channel.toUpperCase()} 最小二乘建议
                    </span>
                    <button
                      type="button"
                      onClick={() => void copyRec(rec)}
                      className="inline-flex cursor-pointer items-center gap-1 rounded-full bg-[var(--md-surface)] px-2 py-0.5 text-[10px] font-medium text-[var(--md-text-muted)] hover:text-[var(--md-text)]"
                    >
                      {copiedRec === rec.channel ? (
                        <Check className="h-3 w-3 text-emerald-600" />
                      ) : (
                        <Copy className="h-3 w-3" />
                      )}
                      复制
                    </button>
                  </div>

                  <div className="grid grid-cols-2 gap-1.5 font-mono-num">
                    <div className="rounded-[10px] bg-[var(--md-surface)] px-2.5 py-1.5">
                      <div className="text-[10px] text-[var(--md-text-muted)]">
                        增益 Gain (当前 {rec.curGain})
                      </div>
                      <div className="mt-0.5 text-sm font-bold text-[var(--md-text)]">
                        {rec.recGain}
                        <span className="ml-1 text-[11px] font-semibold text-[var(--md-primary)]">
                          ({rec.deltaGain >= 0 ? '+' : ''}
                          {rec.deltaGain})
                        </span>
                      </div>
                    </div>
                    <div className="rounded-[10px] bg-[var(--md-surface)] px-2.5 py-1.5">
                      <div className="text-[10px] text-[var(--md-text-muted)]">
                        零偏 Offset (当前 {rec.curOffset})
                      </div>
                      <div className="mt-0.5 text-sm font-bold text-[var(--md-text)]">
                        {rec.recOffset}
                        <span className="ml-1 text-[11px] font-semibold text-[var(--md-primary)]">
                          ({rec.deltaOffset >= 0 ? '+' : ''}
                          {rec.deltaOffset})
                        </span>
                      </div>
                    </div>
                  </div>

                  <div className="mt-1.5 flex items-center justify-between font-mono-num text-[11px] text-[var(--md-text-muted)]">
                    <span>
                      残余斜率 {rec.slopeErrPct >= 0 ? '+' : ''}
                      {rec.slopeErrPct.toFixed(2)}%
                    </span>
                    <span className="font-semibold text-emerald-700 dark:text-emerald-400">
                      预估 RMSE {rec.beforeRmseMv.toFixed(2)} → {rec.estAfterRmseMv.toFixed(2)} mV
                    </span>
                  </div>
                  {!rec.inRange && (
                    <div className="mt-1 text-[10px] font-medium text-rose-600">
                      建议值超出固件安全限幅 (Gain 8500~11500, Offset ±2000)，请核查硬件。
                    </div>
                  )}
                </div>
              ))}
            </div>
          ) : (
            <div className="rounded-[14px] bg-[var(--md-surface-container)] p-3 text-xs text-[var(--md-text-muted)]">
              扫点完成后将基于全量程偏差做最小二乘拟合，结合当前生效系数给出建议的 Gain / Offset 优化值。
            </div>
          )}
        </div>
      </div>

      {/* ================= RIGHT (8 cols): Error Curve Chart + Per-Point Table ================= */}
      <div className="col-span-12 flex min-h-0 flex-col gap-3.5 lg:col-span-8">
        {/* ECharts Curve Card */}
        <div className="flex h-[52%] min-h-[220px] flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-1.5 flex items-center justify-between">
            <span className="text-sm font-bold text-[var(--md-text)]">
              {chartMode === 'err' ? '全量程偏差曲线 (mV)' : '设定值 vs ADC 回采曲线 (V)'}
            </span>
            <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
              {(
                [
                  ['err', '偏差曲线 (mV)'],
                  ['curve', '线性对照 (V)'],
                ] as const
              ).map(([k, label]) => (
                <button
                  key={k}
                  type="button"
                  onClick={() => setChartMode(k)}
                  className={`cursor-pointer rounded-full px-3 py-0.5 font-medium transition ${
                    chartMode === k
                      ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                      : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                  }`}
                >
                  {label}
                </button>
              ))}
            </div>
          </div>

          <div className="relative min-h-0 flex-1">
            <div ref={chartBoxRef} className="h-full w-full" />
            {results.length === 0 && (
              <div className="pointer-events-none absolute inset-0 flex items-center justify-center text-xs text-[var(--md-text-muted)]">
                暂无扫点数据，开始测试后将实时绘制曲线...
              </div>
            )}
          </div>
        </div>

        {/* Detailed Point-by-Point Table */}
        <div className="flex min-h-0 flex-1 flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-2 flex items-center justify-between">
            <span className="text-sm font-bold text-[var(--md-text)]">
              逐点测试明细 ({results.length})
            </span>
            <span className="text-[11px] text-[var(--md-text-muted)]">
              按当前 VDDA 基准实时换算，测试结束后自动恢复原 DAC 设定
            </span>
          </div>

          <div className="min-h-0 flex-1 overflow-y-auto rounded-[14px] border border-[var(--md-outline)]">
            <table className="w-full text-left font-mono-num text-xs">
              <thead className="sticky top-0 bg-[var(--md-surface-container)] text-[11px] text-[var(--md-text-muted)]">
                <tr>
                  <th className="px-3 py-1.5">#</th>
                  <th className="px-2 py-1.5">通道</th>
                  <th className="px-2 py-1.5 text-right">设定 (V)</th>
                  <th className="px-2 py-1.5 text-right">ADC原始</th>
                  <th className="px-2 py-1.5 text-right">回采 (mV)</th>
                  <th className="px-2 py-1.5 text-right">偏差 (mV)</th>
                  <th className="px-3 py-1.5 text-center">判定</th>
                </tr>
              </thead>
              <tbody>
                {results.length === 0 ? (
                  <tr>
                    <td colSpan={7} className="py-6 text-center font-sans text-xs text-[var(--md-text-muted)]">
                      等待测试数据...
                    </td>
                  </tr>
                ) : (
                  results.map((r) => (
                    <tr
                      key={r.idx}
                      className="border-t border-[var(--md-outline)] hover:bg-[var(--md-surface-container)]/40"
                    >
                      <td className="px-3 py-1 text-[var(--md-text-muted)]">{r.idx}</td>
                      <td className="px-2 py-1 font-semibold">
                        <span
                          className={
                            r.channel === 'cv'
                              ? 'text-emerald-700 dark:text-emerald-400'
                              : 'text-blue-700 dark:text-blue-400'
                          }
                        >
                          {r.channel.toUpperCase()}
                        </span>
                      </td>
                      <td className="px-2 py-1 text-right font-semibold text-[var(--md-text)]">
                        {r.set_v.toFixed(4)}
                      </td>
                      <td className="px-2 py-1 text-right text-[var(--md-text-muted)]">
                        {r.adc_raw.toFixed(1)}
                      </td>
                      <td className="px-2 py-1 text-right text-[var(--md-text)]">
                        {r.meas_mv.toFixed(1)}
                      </td>
                      <td
                        className={`px-2 py-1 text-right font-bold ${
                          r.passed
                            ? 'text-emerald-700 dark:text-emerald-400'
                            : 'text-rose-600 dark:text-rose-400'
                        }`}
                      >
                        {r.err_mv >= 0 ? '+' : ''}
                        {r.err_mv.toFixed(2)}
                      </td>
                      <td className="px-3 py-1 text-center">
                        <span
                          className={`rounded-full px-2 py-0.5 text-[10px] font-bold ${
                            r.passed
                              ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300'
                              : 'bg-rose-500/15 text-rose-600 dark:text-rose-400'
                          }`}
                        >
                          {r.passed ? 'PASS' : 'FAIL'}
                        </span>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
  );
}
