import { useEffect, useRef, useState } from 'react';
import * as echarts from 'echarts';
import { Check, Download, Pause, Play, Trash2 } from 'lucide-react';
import type { HistoryPoint } from '../types';

interface Props {
  history: HistoryPoint[];
  dark: boolean;
  onClear: () => void;
}

const CHANNELS = [
  { key: 'vout', label: '电压 V', color: '#0F9D58', darkColor: '#34D399', yAxisIndex: 0 },
  { key: 'iout', label: '电流 A', color: '#1A73E8', darkColor: '#60A5FA', yAxisIndex: 1 },
  { key: 'power', label: '功率 W', color: '#E37400', darkColor: '#FBBF24', yAxisIndex: 0 },
  { key: 'ta', label: 'TA °C', color: '#D93025', darkColor: '#FB7185', yAxisIndex: 1 },
  { key: 'tb', label: 'TB °C', color: '#9334E6', darkColor: '#C084FC', yAxisIndex: 1 },
] as const;

type ChannelKey = (typeof CHANNELS)[number]['key'];

export function TelemetryChart({ history, dark, onClear }: Props) {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const chartRef = useRef<echarts.ECharts | null>(null);

  const [paused, setPaused] = useState(false);
  const [windowSize, setWindowSize] = useState<number>(180);
  const [visible, setVisible] = useState<Record<ChannelKey, boolean>>({
    vout: true,
    iout: true,
    power: false,
    ta: false,
    tb: false,
  });

  const frozenRef = useRef<HistoryPoint[]>([]);
  if (!paused) {
    frozenRef.current = history;
  }
  const activeData = paused ? frozenRef.current : history;
  const sliced = windowSize > 0 ? activeData.slice(-windowSize) : activeData;

  useEffect(() => {
    if (!containerRef.current) return;
    const chart = echarts.init(containerRef.current);
    chartRef.current = chart;

    const ro = new ResizeObserver(() => chart.resize());
    ro.observe(containerRef.current);

    return () => {
      ro.disconnect();
      chart.dispose();
      chartRef.current = null;
    };
  }, []);

  useEffect(() => {
    const chart = chartRef.current;
    if (!chart) return;

    const textColor = dark ? '#9AA2B1' : '#5C6470';
    const gridLine = dark ? 'rgba(227,230,236,0.08)' : 'rgba(25,28,32,0.07)';
    const bgTooltip = dark ? 'rgba(25,28,34,0.96)' : 'rgba(255,255,255,0.98)';
    const borderTooltip = dark ? 'rgba(227,230,236,0.12)' : 'rgba(25,28,32,0.08)';

    const hasData = sliced.length > 0;
    const labels = hasData
      ? sliced.map((p) => p.ts.slice(0, 8))
      : ['00:00', '00:10', '00:20', '00:30', '00:40', '00:50'];

    const series: echarts.SeriesOption[] = CHANNELS.filter((ch) => visible[ch.key]).map((ch) => {
      const c = dark ? ch.darkColor : ch.color;
      return {
        name: ch.label,
        type: 'line',
        yAxisIndex: ch.yAxisIndex,
        showSymbol: false,
        smooth: 0.25,
        animation: false,
        lineStyle: { width: 2.5, color: c },
        itemStyle: { color: c },
        areaStyle:
          ch.key === 'vout' || ch.key === 'iout'
            ? {
                color: new echarts.graphic.LinearGradient(0, 0, 0, 1, [
                  { offset: 0, color: `${c}26` },
                  { offset: 1, color: `${c}00` },
                ]),
              }
            : undefined,
        data: hasData ? sliced.map((p) => p[ch.key]) : [],
      };
    });

    chart.setOption(
      {
        backgroundColor: 'transparent',
        tooltip: {
          trigger: 'axis',
          backgroundColor: bgTooltip,
          borderColor: borderTooltip,
          borderRadius: 12,
          padding: [8, 12],
          textStyle: { color: dark ? '#E3E6EC' : '#191C20', fontSize: 12, fontFamily: 'Consolas, monospace' },
        },
        grid: { left: 46, right: 44, top: 22, bottom: 24 },
        xAxis: {
          type: 'category',
          data: labels,
          boundaryGap: false,
          axisLine: { lineStyle: { color: gridLine } },
          axisTick: { show: false },
          splitLine: { show: true, lineStyle: { color: gridLine, type: 'dashed' } },
          axisLabel: { color: textColor, fontSize: 10, fontFamily: 'Consolas, monospace' },
        },
        yAxis: [
          {
            type: 'value',
            name: 'V / W',
            min: hasData ? undefined : 0,
            max: hasData ? undefined : 65,
            nameTextStyle: { color: textColor, fontSize: 10, padding: [0, 0, 0, 8] },
            scale: true,
            splitLine: { lineStyle: { color: gridLine } },
            axisLabel: { color: textColor, fontSize: 10, fontFamily: 'Consolas, monospace' },
          },
          {
            type: 'value',
            name: 'A / °C',
            min: hasData ? undefined : 0,
            max: hasData ? undefined : 25,
            nameTextStyle: { color: textColor, fontSize: 10, padding: [0, 8, 0, 0] },
            scale: true,
            splitLine: { show: false },
            axisLabel: { color: textColor, fontSize: 10, fontFamily: 'Consolas, monospace' },
          },
        ],
        series,
      },
      true
    );
  }, [sliced, visible, dark]);

  const toggleChannel = (key: ChannelKey) => {
    setVisible((prev) => ({ ...prev, [key]: !prev[key] }));
  };

  return (
    <div className="flex min-h-0 flex-1 flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
      {/* M3 Filter Chip Toolbar */}
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <div className="flex flex-wrap items-center gap-1.5">
          <span className="mr-1 text-sm font-semibold text-[var(--md-text)]">实时遥测曲线</span>
          {CHANNELS.map((ch) => {
            const on = visible[ch.key];
            const c = dark ? ch.darkColor : ch.color;
            return (
              <button
                key={ch.key}
                onClick={() => toggleChannel(ch.key)}
                className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-medium transition active:scale-95 ${
                  on
                    ? 'bg-[var(--md-primary-container)] text-[var(--md-on-primary-container)]'
                    : 'bg-[var(--md-surface-container)] text-[var(--md-text-muted)] hover:bg-[var(--md-surface-container-high)]'
                }`}
              >
                {on ? (
                  <Check className="h-3 w-3" style={{ color: c }} />
                ) : (
                  <span className="h-2 w-2 rounded-full" style={{ backgroundColor: c }} />
                )}
                {ch.label}
              </button>
            );
          })}
        </div>

        <div className="flex items-center gap-1.5">
          <select
            value={windowSize}
            onChange={(e) => setWindowSize(Number(e.target.value))}
            className="rounded-full bg-[var(--md-surface-container)] px-3 py-1 text-xs font-medium text-[var(--md-text)] outline-none transition hover:bg-[var(--md-surface-container-high)]"
          >
            <option value={60} className="bg-[var(--md-surface)]">60 点</option>
            <option value={180} className="bg-[var(--md-surface)]">180 点</option>
            <option value={600} className="bg-[var(--md-surface)]">600 点</option>
            <option value={0} className="bg-[var(--md-surface)]">全部</option>
          </select>

          <button
            onClick={() => setPaused((p) => !p)}
            className={`inline-flex items-center gap-1 rounded-full px-3 py-1 text-xs font-medium transition active:scale-95 ${
              paused
                ? 'bg-amber-500/20 text-amber-700 dark:text-amber-300'
                : 'bg-[var(--md-surface-container)] text-[var(--md-text)] hover:bg-[var(--md-surface-container-high)]'
            }`}
          >
            {paused ? <Play className="h-3.5 w-3.5" /> : <Pause className="h-3.5 w-3.5" />}
            {paused ? '继续' : '暂停'}
          </button>

          <a
            href="/api/history/export"
            download="llc_telemetry.csv"
            className="inline-flex items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-3 py-1 text-xs font-medium text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] active:scale-95"
          >
            <Download className="h-3.5 w-3.5" />
            CSV
          </a>

          <button
            onClick={onClear}
            className="rounded-full bg-[var(--md-surface-container)] p-1.5 text-[var(--md-text-muted)] transition hover:bg-rose-500/15 hover:text-rose-600 dark:hover:text-rose-400"
            title="清空波形"
          >
            <Trash2 className="h-3.5 w-3.5" />
          </button>
        </div>
      </div>

      {/* Rounded Tonal Chart Well */}
      <div className="relative min-h-0 flex-1 overflow-hidden rounded-[16px] bg-[var(--md-surface-container)]/60">
        <div ref={containerRef} className="h-full w-full" />
        {sliced.length === 0 && (
          <div className="pointer-events-none absolute inset-0 flex items-center justify-center">
            <span className="rounded-full bg-[var(--md-surface)]/90 px-4 py-1.5 text-xs font-medium text-[var(--md-text-muted)] shadow-sm backdrop-blur">
              连接设备并接收遥测数据后，实时曲线将自动绘制
            </span>
          </div>
        )}
      </div>
    </div>
  );
}
