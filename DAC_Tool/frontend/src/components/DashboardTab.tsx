import { useEffect, useRef, useState } from 'react';
import {
  Activity,
  AlertTriangle,
  Cpu,
  Fan,
  Gauge,
  Minus,
  Pause,
  Play,
  Plus,
  Power,
  RotateCcw,
  Sliders,
  Terminal,
  Thermometer,
  Trash2,
  Zap,
} from 'lucide-react';
import { api } from '../api';
import { DacControlPanel } from './DacControlPanel';
import type {
  AdcRaw,
  ConnectionStatus,
  DeviceInfo,
  LogEntry,
  ParamDef,
  RawLogEntry,
  Stats,
  Telemetry,
} from '../types';

interface Props {
  status: ConnectionStatus;
  telemetry: Telemetry;
  adcRaw: AdcRaw;
  deviceInfo: DeviceInfo;
  params: ParamDef[];
  paramValues: Record<string, number>;
  stats: Stats;
  logs: LogEntry[];
  rawLogs: RawLogEntry[];
  dark: boolean;
  notify: (msg: string, type?: 'ok' | 'err') => void;
  onOpenCalib: () => void;
  onClearLogs: () => void;
  onClearRawLogs: () => void;
}

const V_PRESETS = [42, 48, 54, 60];
const I_PRESETS = [2, 5, 10, 20];

function m3TrackBg(value: number, min: number, max: number, activeColor: string) {
  const pct = max > min ? Math.max(0, Math.min(100, ((value - min) / (max - min)) * 100)) : 0;
  return `linear-gradient(to right, ${activeColor} 0%, ${activeColor} ${pct}%, var(--md-surface-container-high) ${pct}%, var(--md-surface-container-high) 100%)`;
}

export function DashboardTab({
  status,
  telemetry,
  adcRaw,
  deviceInfo,
  params,
  paramValues,
  stats,
  logs,
  rawLogs,
  dark,
  notify,
  onOpenCalib,
  onClearLogs,
  onClearRawLogs,
}: Props) {
  const [targetV, setTargetV] = useState(48.0);
  const [targetVStr, setTargetVStr] = useState('48.00');
  const [targetI, setTargetI] = useState(5.0);
  const [targetIStr, setTargetIStr] = useState('5.00');
  const [fanDuty, setFanDuty] = useState(50);

  const [selectedParamId, setSelectedParamId] = useState<number>(params[0]?.id ?? 1);
  const [paramValStr, setParamValStr] = useState<string>(String(params[0]?.default ?? 83000));
  const [auxTab, setAuxTab] = useState<'fan_param' | 'dac' | 'diag'>('fan_param');
  const [mtuInput, setMtuInput] = useState<string>('200');

  // Log panel state
  const [logMode, setLogMode] = useState<'split' | 'raw' | 'event'>('split');
  const [rawView, setRawView] = useState<'HEX' | 'ASCII' | 'BOTH'>('HEX');
  const [logPaused, setLogPaused] = useState(false);

  const logBoxRef = useRef<HTMLDivElement | null>(null);
  const rawBoxRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    const val = paramValues[String(selectedParamId)];
    if (val !== undefined) {
      setParamValStr(String(val));
    }
  }, [paramValues, selectedParamId]);

  useEffect(() => {
    if (!logPaused && logBoxRef.current) {
      logBoxRef.current.scrollTop = logBoxRef.current.scrollHeight;
    }
  }, [logs.length, logPaused]);

  useEffect(() => {
    if (!logPaused && rawBoxRef.current) {
      rawBoxRef.current.scrollTop = rawBoxRef.current.scrollHeight;
    }
  }, [rawLogs.length, logPaused]);

  const exec = async (fn: () => Promise<unknown>, okMsg?: string) => {
    try {
      await fn();
      if (okMsg) notify(okMsg, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    }
  };

  const clampV = (v: number) =>
    Math.max(deviceInfo.vout_min_v, Math.min(deviceInfo.vout_max_v, v));
  const clampI = (i: number) => Math.max(0.2, Math.min(deviceInfo.iout_max_a, i));

  const applyVout = (valOverride?: number) => {
    const parsed = valOverride ?? parseFloat(targetVStr);
    if (Number.isNaN(parsed)) return notify('请输入合法的电压数值', 'err');
    const clamped = clampV(parsed);
    setTargetV(clamped);
    setTargetVStr(clamped.toFixed(2));
    exec(() => api.setVi(clamped, undefined));
  };

  const applyIout = (valOverride?: number) => {
    const parsed = valOverride ?? parseFloat(targetIStr);
    if (Number.isNaN(parsed)) return notify('请输入合法的电流数值', 'err');
    const clamped = clampI(parsed);
    setTargetI(clamped);
    setTargetIStr(clamped.toFixed(2));
    exec(() => api.setVi(undefined, clamped));
  };

  const stepV = (delta: number) => {
    const cur = parseFloat(targetVStr);
    const next = clampV((Number.isNaN(cur) ? targetV : cur) + delta);
    setTargetV(next);
    setTargetVStr(next.toFixed(2));
  };

  const stepI = (delta: number) => {
    const cur = parseFloat(targetIStr);
    const next = clampI((Number.isNaN(cur) ? targetI : cur) + delta);
    setTargetI(next);
    setTargetIStr(next.toFixed(2));
  };

  const isRunning = telemetry.state_code === 2 || telemetry.state_code === 1;
  const hasFault = telemetry.faults.length > 0;

  const vddaMv = paramValues['5'] ?? 3300;
  const isenseMvPerA = paramValues['4'] ?? 100;
  const liveDcvMv =
    adcRaw.dac_cv !== null ? Math.round((adcRaw.dac_cv * vddaMv) / 4095) : deviceInfo.dcv_mv;
  const liveDccMv =
    adcRaw.dac_cc !== null ? Math.round((adcRaw.dac_cc * vddaMv) / 4095) : deviceInfo.dcc_mv;

  // 与下位机 power_ctrl.c 完全一致的 VOUT/IOUT -> DAC 换算公式
  const previewV = (() => {
    const parsed = parseFloat(targetVStr);
    return Number.isNaN(parsed) ? targetV : parsed;
  })();
  const previewI = (() => {
    const parsed = parseFloat(targetIStr);
    return Number.isNaN(parsed) ? targetI : parsed;
  })();
  const calcDacCvV = (() => {
    const voutMv = Math.max(39272, Math.min(79603, Math.round(previewV * 1000)));
    const diffMv = 79603 - voutMv;
    const dac01Mv = Math.floor((diffMv * 100000 + Math.floor(161323 / 2)) / 161323);
    return Math.min(25000, Math.max(0, dac01Mv)) / 10000;
  })();
  const calcDacCcV = (() => {
    const ioutMa = Math.max(0, Math.min(50000, Math.round(previewI * 1000)));
    const iref01Mv = Math.min(30000, Math.floor((ioutMa * isenseMvPerA + 50) / 100));
    const dac01Mv =
      iref01Mv > 177
        ? Math.floor(((iref01Mv - 177) * 10000 + Math.floor(9912 / 2)) / 9912)
        : 0;
    return Math.min(25000, Math.max(0, dac01Mv)) / 10000;
  })();

  const vColor = dark ? '#34D399' : '#0F9D58';
  const iColor = dark ? '#60A5FA' : '#1A73E8';

  const vPct =
    telemetry.vout !== null
      ? Math.max(
          0,
          Math.min(
            100,
            ((telemetry.vout - deviceInfo.vout_min_v) /
              Math.max(1, deviceInfo.vout_max_v - deviceInfo.vout_min_v)) *
              100
          )
        )
      : 0;
  const iPct =
    telemetry.iout !== null
      ? Math.max(0, Math.min(100, (telemetry.iout / Math.max(1, deviceInfo.iout_max_a)) * 100))
      : 0;

  return (
    <div className="grid h-full min-h-0 grid-cols-12 gap-3.5">
      {/* ================= LEFT STAGE (8 cols): Data Readouts + Live Serial/BLE Logs ================= */}
      <div className="col-span-12 flex min-h-0 flex-col gap-3.5 lg:col-span-8">
        {/* 1. Primary 4 KPI Cards */}
        <div className="grid shrink-0 grid-cols-4 gap-3">
          {/* VOUT */}
          <div className="rounded-[20px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
            <div className="flex items-center justify-between">
              <span className="text-xs font-medium text-[var(--md-text-muted)]">实测输出电压</span>
              <span className="flex h-7 w-7 items-center justify-center rounded-full bg-emerald-500/12 text-emerald-600 dark:text-emerald-400">
                <Zap className="h-4 w-4" />
              </span>
            </div>
            <div className="mt-2 flex items-baseline gap-1.5">
              <span className="font-mono-num text-[32px] leading-none font-bold tracking-tight text-emerald-700 dark:text-emerald-400">
                {telemetry.vout !== null ? telemetry.vout.toFixed(2).padStart(5, '0') : '--.--'}
              </span>
              <span className="font-mono-num text-sm font-semibold text-[var(--md-text-muted)]">V</span>
            </div>
            <div className="mt-3 flex items-center gap-2">
              <div className="h-1.5 flex-1 overflow-hidden rounded-full bg-[var(--md-surface-container-high)]">
                <div
                  className="h-full rounded-full bg-emerald-500 transition-all duration-200"
                  style={{ width: `${vPct}%` }}
                />
              </div>
              <span className="font-mono-num text-[11px] text-[var(--md-text-muted)]">
                设定 {targetV.toFixed(1)}V
              </span>
            </div>
          </div>

          {/* IOUT */}
          <div className="rounded-[20px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
            <div className="flex items-center justify-between">
              <span className="text-xs font-medium text-[var(--md-text-muted)]">实测输出电流</span>
              <span className="flex h-7 w-7 items-center justify-center rounded-full bg-blue-500/12 text-blue-600 dark:text-blue-400">
                <Activity className="h-4 w-4" />
              </span>
            </div>
            <div className="mt-2 flex items-baseline gap-1.5">
              <span className="font-mono-num text-[32px] leading-none font-bold tracking-tight text-blue-700 dark:text-blue-400">
                {telemetry.iout !== null ? telemetry.iout.toFixed(2).padStart(5, '0') : '--.--'}
              </span>
              <span className="font-mono-num text-sm font-semibold text-[var(--md-text-muted)]">A</span>
            </div>
            <div className="mt-3 flex items-center gap-2">
              <div className="h-1.5 flex-1 overflow-hidden rounded-full bg-[var(--md-surface-container-high)]">
                <div
                  className="h-full rounded-full bg-blue-500 transition-all duration-200"
                  style={{ width: `${iPct}%` }}
                />
              </div>
              <span className="font-mono-num text-[11px] text-[var(--md-text-muted)]">
                限流 {targetI.toFixed(1)}A
              </span>
            </div>
          </div>

          {/* POWER */}
          <div className="rounded-[20px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
            <div className="flex items-center justify-between">
              <span className="text-xs font-medium text-[var(--md-text-muted)]">实时输出功率</span>
              <span className="flex h-7 w-7 items-center justify-center rounded-full bg-amber-500/12 text-amber-600 dark:text-amber-400">
                <Gauge className="h-4 w-4" />
              </span>
            </div>
            <div className="mt-2 flex items-baseline gap-1.5">
              <span className="font-mono-num text-[32px] leading-none font-bold tracking-tight text-amber-700 dark:text-amber-400">
                {telemetry.power !== null ? telemetry.power.toFixed(1).padStart(5, '0') : '---.-'}
              </span>
              <span className="font-mono-num text-sm font-semibold text-[var(--md-text-muted)]">W</span>
            </div>
            <div className="mt-3 flex items-center justify-between text-[11px] text-[var(--md-text-muted)]">
              <span>工作模式</span>
              <span
                className={`rounded-full px-2 py-0.5 font-semibold ${
                  telemetry.cc_mode
                    ? 'bg-amber-500/15 text-amber-700 dark:text-amber-300'
                    : 'bg-[var(--md-primary-container)] text-[var(--md-on-primary-container)]'
                }`}
              >
                {telemetry.cc_mode ? 'CC 限流' : 'CV 恒压'}
              </span>
            </div>
          </div>

          {/* STATE */}
          <div className="flex flex-col justify-between rounded-[20px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
            <div className="flex items-center justify-between">
              <span className="text-xs font-medium text-[var(--md-text-muted)]">电源运行状态</span>
              <span
                className={`inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-semibold ${
                  hasFault
                    ? 'bg-rose-500/15 text-rose-600 dark:text-rose-400'
                    : 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300'
                }`}
              >
                {hasFault && <AlertTriangle className="h-3 w-3" />}
                {hasFault ? telemetry.faults.join('/') : '系统正常'}
              </span>
            </div>
            <div className="mt-2 flex items-center gap-2.5">
              <span
                className={`h-3 w-3 rounded-full ${
                  telemetry.state_code === 2
                    ? 'bg-emerald-500'
                    : telemetry.state_code === 3
                      ? 'bg-rose-500'
                      : telemetry.state_code === 1
                        ? 'bg-amber-500'
                        : 'bg-[var(--md-text-muted)]/40'
                }`}
              />
              <span className="font-mono-num text-2xl font-bold tracking-tight text-[var(--md-text)]">
                {telemetry.state}
              </span>
            </div>
            <div className="mt-3 font-mono-num text-[11px] text-[var(--md-text-muted)]">
              帧计数 RX {stats.rx_count} · CRC错 {stats.crc_errors}
            </div>
          </div>
        </div>

        {/* 2. Detailed Telemetry & 6-Channel Raw ADC Grid */}
        <div className="shrink-0 rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-2.5 flex items-center justify-between">
            <span className="text-sm font-semibold text-[var(--md-text)]">
              详细遥测与 12-bit 原始 ADC (0x85)
            </span>
            <div className="flex items-center gap-2">
              <span className="font-mono-num text-xs text-[var(--md-text-muted)]">
                量程 {deviceInfo.vout_min_v.toFixed(2)}~{deviceInfo.vout_max_v.toFixed(2)}V ·{' '}
                {deviceInfo.iout_max_a.toFixed(1)}A · I0={deviceInfo.izero}
              </span>
              <button
                onClick={() => exec(() => api.sysAction(4))}
                className="rounded-full bg-[var(--md-surface-container)] px-2.5 py-0.5 text-xs font-medium text-[var(--md-text)] transition hover:bg-[var(--md-primary-container)] hover:text-[var(--md-on-primary-container)]"
                title="主动查询一次原始 ADC (0x06 0x04)"
              >
                读 ADC
              </button>
            </div>
          </div>

          {/* Row 1: Hardware Status */}
          <div className="mb-2.5 grid grid-cols-4 gap-2">
            <div className="rounded-[14px] bg-[var(--md-surface-container)] px-3 py-2">
              <div className="flex items-center gap-1 text-[11px] text-[var(--md-text-muted)]">
                <Thermometer className="h-3.5 w-3.5 text-rose-500" />
                温度 TA / TB
              </div>
              <div className="mt-0.5 font-mono-num text-sm font-bold text-[var(--md-text)]">
                {telemetry.ta !== null ? `${telemetry.ta.toFixed(1)}°` : '--'} /{' '}
                {telemetry.tb !== null ? `${telemetry.tb.toFixed(1)}°` : '--'}
              </div>
            </div>

            <div className="rounded-[14px] bg-[var(--md-surface-container)] px-3 py-2">
              <div className="flex items-center gap-1 text-[11px] text-[var(--md-text-muted)]">
                <Fan className="h-3.5 w-3.5 text-sky-500" />
                风扇 PWM
              </div>
              <div className="mt-0.5 flex items-baseline justify-between font-mono-num text-sm font-bold text-[var(--md-text)]">
                <span>{telemetry.fan !== null ? `${telemetry.fan}%` : '--%'}</span>
                <span className="text-[11px] font-medium text-[var(--md-text-muted)]">
                  {telemetry.fan_manual ? '手动' : '自动'}
                </span>
              </div>
            </div>

            <div className="rounded-[14px] bg-[var(--md-surface-container)] px-3 py-2">
              <div className="flex items-center gap-1 text-[11px] text-[var(--md-text-muted)]">
                <Sliders className="h-3.5 w-3.5 text-emerald-600 dark:text-emerald-400" />
                DAC_CV / CC 设定
              </div>
              <div className="mt-0.5 font-mono-num text-sm font-bold text-[var(--md-text)]">
                {telemetry.dac_cv !== null ? telemetry.dac_cv.toFixed(3) : '-.---'} /{' '}
                {telemetry.dac_cc !== null ? telemetry.dac_cc.toFixed(3) : '-.---'}V
              </div>
            </div>

            <div className="rounded-[14px] bg-[var(--md-surface-container)] px-3 py-2">
              <div className="flex items-center gap-1 text-[11px] text-[var(--md-text-muted)]">
                <Cpu className="h-3.5 w-3.5 text-[var(--md-primary)]" />
                ADC 回采 CV / CC
              </div>
              <div className="mt-0.5 font-mono-num text-sm font-bold text-[var(--md-text)]">
                {liveDcvMv} / {liveDccMv} mV
              </div>
            </div>
          </div>

          {/* Row 2: 6-Channel Live 12-bit Raw ADC */}
          <div className="grid grid-cols-6 gap-2">
            {(
              [
                ['CH0 VOUT', 'PA4', adcRaw.vout],
                ['CH1 DAC_CV', 'PA5', adcRaw.dac_cv],
                ['CH2 IOUT', 'PA6', adcRaw.iout],
                ['CH3 DAC_CC', 'PA7', adcRaw.dac_cc],
                ['CH4 TEMP_A', 'PB0', adcRaw.temp_a],
                ['CH5 TEMP_B', 'PB1', adcRaw.temp_b],
              ] as const
            ).map(([name, pin, val]) => {
              const mv = val !== null ? Math.round((val * vddaMv) / 4095) : null;
              return (
                <div
                  key={name}
                  className="rounded-[14px] bg-[var(--md-surface-container-high)]/75 px-2.5 py-2"
                >
                  <div className="flex items-center justify-between text-[10px] font-medium text-[var(--md-text-muted)]">
                    <span>{name}</span>
                    <span className="font-mono-num">{pin}</span>
                  </div>
                  <div className="mt-0.5 font-mono-num text-base font-bold text-[var(--md-text)]">
                    {val !== null ? val : '----'}
                  </div>
                  <div className="font-mono-num text-[11px] text-[var(--md-text-muted)]">
                    {mv !== null ? `${mv} mV` : '-- mV'}
                  </div>
                </div>
              );
            })}
          </div>
        </div>

        {/* 3. Live Serial/BLE & System Log Panel (fills remaining space!) */}
        <div className="flex min-h-0 flex-1 flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-2.5 flex flex-wrap items-center justify-between gap-2">
            <div className="flex flex-wrap items-center gap-2">
              <span className="inline-flex items-center gap-1.5 text-sm font-semibold text-[var(--md-text)]">
                <Terminal className="h-4 w-4 text-[var(--md-primary)]" />
                通信与事件日志
              </span>

              <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
                {(
                  [
                    ['split', '分栏同显'],
                    ['raw', '串口/蓝牙收发'],
                    ['event', '系统事件'],
                  ] as const
                ).map(([k, label]) => (
                  <button
                    key={k}
                    onClick={() => setLogMode(k)}
                    className={`rounded-full px-3 py-0.5 font-medium transition ${
                      logMode === k
                        ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                        : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                    }`}
                  >
                    {label}
                  </button>
                ))}
              </div>

              {logMode !== 'event' && (
                <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
                  {(['HEX', 'ASCII', 'BOTH'] as const).map((m) => (
                    <button
                      key={m}
                      onClick={() => setRawView(m)}
                      className={`rounded-full px-2.5 py-0.5 font-medium transition ${
                        rawView === m
                          ? 'bg-[var(--md-surface)] font-semibold text-[var(--md-text)] shadow-sm'
                          : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                      }`}
                    >
                      {m === 'BOTH' ? 'Hex+Asc' : m}
                    </button>
                  ))}
                </div>
              )}
            </div>

            <div className="flex items-center gap-1.5">
              <span className="rounded-full bg-[var(--md-surface-container)] px-2.5 py-1 font-mono-num text-[11px] text-[var(--md-text-muted)]">
                TX {stats.tx_bytes}B · RX {stats.rx_bytes}B
              </span>

              <button
                onClick={() => setLogPaused((p) => !p)}
                className={`inline-flex items-center gap-1 rounded-full px-2.5 py-1 text-xs font-medium transition ${
                  logPaused
                    ? 'bg-amber-500/20 text-amber-700 dark:text-amber-300'
                    : 'bg-[var(--md-surface-container)] text-[var(--md-text)] hover:bg-[var(--md-surface-container-high)]'
                }`}
              >
                {logPaused ? <Play className="h-3 w-3" /> : <Pause className="h-3 w-3" />}
                {logPaused ? '继续' : '暂停'}
              </button>

              <button
                onClick={() => {
                  if (logMode === 'raw') onClearRawLogs();
                  else if (logMode === 'event') onClearLogs();
                  else {
                    onClearRawLogs();
                    onClearLogs();
                  }
                }}
                className="inline-flex items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-2.5 py-1 text-xs font-medium text-[var(--md-text-muted)] transition hover:bg-rose-500/15 hover:text-rose-600 dark:hover:text-rose-400"
              >
                <Trash2 className="h-3 w-3" />
                清空
              </button>
            </div>
          </div>

          {/* Log Content Area */}
          <div
            className={`grid min-h-0 flex-1 gap-2.5 ${
              logMode === 'split' ? 'grid-cols-12' : 'grid-cols-1'
            }`}
          >
            {/* Raw Serial/BLE TX & RX Log */}
            {logMode !== 'event' && (
              <div
                className={`flex min-h-0 flex-col rounded-[16px] bg-[var(--md-surface-container)] p-2.5 ${
                  logMode === 'split' ? 'col-span-7' : 'col-span-1'
                }`}
              >
                <div className="mb-1.5 flex items-center justify-between px-1 text-[11px] font-semibold text-[var(--md-text-muted)]">
                  <span>串口 / BLE 原始收发 (Raw TX / RX)</span>
                  <span className="font-mono-num">
                    TX {stats.tx_count} · RX {stats.rx_count}
                  </span>
                </div>
                <div
                  ref={rawBoxRef}
                  className="min-h-0 flex-1 overflow-y-auto px-1 font-mono-num text-xs leading-relaxed"
                >
                  {rawLogs.length === 0 ? (
                    <div className="text-[var(--md-text-muted)]">等待串口/蓝牙收发数据...</div>
                  ) : (
                    rawLogs.map((item, idx) => {
                      const body =
                        rawView === 'HEX'
                          ? item.hex
                          : rawView === 'ASCII'
                            ? item.ascii
                            : `${item.hex}  |  ${item.ascii}`;
                      return (
                        <div key={idx} className="whitespace-pre-wrap break-all">
                          <span className="text-[var(--md-text-muted)]">[{item.ts}] </span>
                          <span
                            className={
                              item.dir === 'TX'
                                ? 'font-medium text-blue-700 dark:text-sky-400'
                                : 'font-medium text-emerald-700 dark:text-emerald-400'
                            }
                          >
                            {item.dir}({item.len}B): {body}
                          </span>
                        </div>
                      );
                    })
                  )}
                </div>
              </div>
            )}

            {/* System Event Log */}
            {logMode !== 'raw' && (
              <div
                className={`flex min-h-0 flex-col rounded-[16px] bg-[var(--md-surface-container)] p-2.5 ${
                  logMode === 'split' ? 'col-span-5' : 'col-span-1'
                }`}
              >
                <div className="mb-1.5 flex items-center justify-between px-1 text-[11px] font-semibold text-[var(--md-text-muted)]">
                  <span>系统事件 (ACK / 诊断)</span>
                  <span className="font-mono-num">CRC_ERR {stats.crc_errors}</span>
                </div>
                <div
                  ref={logBoxRef}
                  className="min-h-0 flex-1 overflow-y-auto px-1 font-mono-num text-xs leading-relaxed"
                >
                  {logs.length === 0 ? (
                    <div className="text-[var(--md-text-muted)]">暂无系统事件...</div>
                  ) : (
                    logs.map((item, idx) => (
                      <div key={idx} className="whitespace-pre-wrap break-all">
                        <span className="text-[var(--md-text-muted)]">[{item.ts}] </span>
                        <span
                          className={
                            item.level === 'ok'
                              ? 'text-emerald-700 dark:text-emerald-400'
                              : item.level === 'err'
                                ? 'text-rose-600 dark:text-rose-400'
                                : item.level === 'warn'
                                  ? 'text-amber-700 dark:text-amber-400'
                                  : 'text-[var(--md-text)]'
                          }
                        >
                          {item.msg}
                        </span>
                      </div>
                    ))
                  )}
                </div>
              </div>
            )}
          </div>
        </div>
      </div>

      {/* ================= RIGHT CONTROL DOCK (4 cols) ================= */}
      <div className="col-span-12 flex min-h-0 flex-col gap-3.5 lg:col-span-4">
        {/* 1. Master Power Control Card */}
        <div className="shrink-0 rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-3 flex items-center justify-between">
            <span className="text-sm font-semibold text-[var(--md-text)]">主输出控制</span>
            <div className="flex items-center gap-1.5">
              <button
                onClick={() => exec(() => api.sysAction(1))}
                className="inline-flex items-center gap-1 rounded-full bg-[var(--md-surface-container)] px-2.5 py-1 text-xs font-medium text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] active:scale-95"
              >
                <RotateCcw className="h-3 w-3" />
                清故障
              </button>
              <button
                onClick={() => exec(() => api.sysAction(2))}
                className="rounded-full bg-[var(--md-surface-container)] px-2.5 py-1 text-xs font-medium text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] active:scale-95"
              >
                电流校零
              </button>
            </div>
          </div>

          <div className="grid grid-cols-2 gap-2.5">
            <button
              onClick={() => exec(() => api.setPower(true))}
              className={`flex items-center justify-center gap-2 rounded-full py-2.5 text-xs font-semibold transition active:scale-[0.97] ${
                isRunning
                  ? 'bg-emerald-600 text-white shadow-md shadow-emerald-600/25'
                  : 'bg-emerald-500/15 text-emerald-700 hover:bg-emerald-500/25 dark:text-emerald-300'
              }`}
            >
              <Power className="h-4 w-4" />
              开启输出 ON
            </button>
            <button
              onClick={() => exec(() => api.setPower(false))}
              className={`flex items-center justify-center gap-2 rounded-full py-2.5 text-xs font-semibold transition active:scale-[0.97] ${
                !isRunning
                  ? 'bg-rose-600 text-white shadow-md shadow-rose-600/20'
                  : 'bg-rose-500/15 text-rose-700 hover:bg-rose-500/25 dark:text-rose-300'
              }`}
            >
              <Power className="h-4 w-4" />
              关闭输出 OFF
            </button>
          </div>
        </div>

        {/* 2. VOUT & IOUT Expressive M3 Slider Card */}
        <div className="shrink-0 space-y-4 rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          {/* VOUT */}
          <div>
            <div className="mb-2 flex items-center justify-between">
              <span className="text-xs font-semibold text-[var(--md-text)]">目标电压 (VOUT)</span>
              <div className="flex items-center gap-1">
                {V_PRESETS.map((v) => (
                  <button
                    key={v}
                    onClick={() => applyVout(v)}
                    className="rounded-full bg-[var(--md-surface-container)] px-2.5 py-0.5 font-mono-num text-xs font-medium text-[var(--md-text-muted)] transition hover:bg-[var(--md-primary-container)] hover:text-[var(--md-on-primary-container)]"
                  >
                    {v}V
                  </button>
                ))}
              </div>
            </div>

            <div className="mb-2.5 py-1">
              <input
                type="range"
                min={deviceInfo.vout_min_v}
                max={deviceInfo.vout_max_v}
                step={0.05}
                value={targetV}
                onChange={(e) => {
                  const v = parseFloat(e.target.value);
                  setTargetV(v);
                  setTargetVStr(v.toFixed(2));
                }}
                className="m3-slider w-full"
                style={
                  {
                    '--slider-color': vColor,
                    background: m3TrackBg(targetV, deviceInfo.vout_min_v, deviceInfo.vout_max_v, vColor),
                  } as React.CSSProperties
                }
              />
            </div>

            <div className="flex items-center gap-1.5">
              <button
                onClick={() => stepV(-0.1)}
                className="flex h-8 w-8 items-center justify-center rounded-full bg-[var(--md-surface-container)] text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] active:scale-95"
                title="-0.1V"
              >
                <Minus className="h-3.5 w-3.5" />
              </button>
              <input
                value={targetVStr}
                onChange={(e) => setTargetVStr(e.target.value)}
                onKeyDown={(e) => e.key === 'Enter' && applyVout()}
                className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface-container)] px-3.5 text-center font-mono-num text-sm font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
              />
              <button
                onClick={() => stepV(0.1)}
                className="flex h-8 w-8 items-center justify-center rounded-full bg-[var(--md-surface-container)] text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] active:scale-95"
                title="+0.1V"
              >
                <Plus className="h-3.5 w-3.5" />
              </button>
              <button
                onClick={() => applyVout()}
                className="h-8 rounded-full bg-[var(--md-primary)] px-4 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 active:scale-95"
              >
                下发
              </button>
            </div>
            <div className="mt-1.5 flex items-center justify-between px-1 text-[11px]">
              <span className="text-[var(--md-text-muted)]">
                计算 DAC_CV:{' '}
                <strong className="font-mono-num text-emerald-600 dark:text-emerald-400">
                  {calcDacCvV.toFixed(4)} V
                </strong>
              </span>
              {telemetry.dac_cv !== null && (
                <span className="font-mono-num text-[var(--md-text-muted)]">
                  当前输出: {telemetry.dac_cv.toFixed(3)} V
                </span>
              )}
            </div>
          </div>

          {/* IOUT */}
          <div>
            <div className="mb-2 flex items-center justify-between">
              <span className="text-xs font-semibold text-[var(--md-text)]">限流电流 (IOUT)</span>
              <div className="flex items-center gap-1">
                {I_PRESETS.map((i) => (
                  <button
                    key={i}
                    onClick={() => applyIout(i)}
                    className="rounded-full bg-[var(--md-surface-container)] px-2.5 py-0.5 font-mono-num text-xs font-medium text-[var(--md-text-muted)] transition hover:bg-[var(--md-primary-container)] hover:text-[var(--md-on-primary-container)]"
                  >
                    {i}A
                  </button>
                ))}
              </div>
            </div>

            <div className="mb-2.5 py-1">
              <input
                type="range"
                min={0.2}
                max={deviceInfo.iout_max_a}
                step={0.05}
                value={targetI}
                onChange={(e) => {
                  const v = parseFloat(e.target.value);
                  setTargetI(v);
                  setTargetIStr(v.toFixed(2));
                }}
                className="m3-slider w-full"
                style={
                  {
                    '--slider-color': iColor,
                    background: m3TrackBg(targetI, 0.2, deviceInfo.iout_max_a, iColor),
                  } as React.CSSProperties
                }
              />
            </div>

            <div className="flex items-center gap-1.5">
              <button
                onClick={() => stepI(-0.5)}
                className="flex h-8 w-8 items-center justify-center rounded-full bg-[var(--md-surface-container)] text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] active:scale-95"
                title="-0.5A"
              >
                <Minus className="h-3.5 w-3.5" />
              </button>
              <input
                value={targetIStr}
                onChange={(e) => setTargetIStr(e.target.value)}
                onKeyDown={(e) => e.key === 'Enter' && applyIout()}
                className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface-container)] px-3.5 text-center font-mono-num text-sm font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
              />
              <button
                onClick={() => stepI(0.5)}
                className="flex h-8 w-8 items-center justify-center rounded-full bg-[var(--md-surface-container)] text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] active:scale-95"
                title="+0.5A"
              >
                <Plus className="h-3.5 w-3.5" />
              </button>
              <button
                onClick={() => applyIout()}
                className="h-8 rounded-full bg-[var(--md-primary)] px-4 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 active:scale-95"
              >
                下发
              </button>
            </div>
            <div className="mt-1.5 flex items-center justify-between px-1 text-[11px]">
              <span
                className="text-[var(--md-text-muted)]"
                title={`按当前电流灵敏度 ${isenseMvPerA} mV/A 计算`}
              >
                计算 DAC_CC:{' '}
                <strong className="font-mono-num text-blue-600 dark:text-blue-400">
                  {calcDacCcV.toFixed(4)} V
                </strong>
              </span>
              {telemetry.dac_cc !== null && (
                <span className="font-mono-num text-[var(--md-text-muted)]">
                  当前输出: {telemetry.dac_cc.toFixed(3)} V
                </span>
              )}
            </div>
          </div>
        </div>

        {/* 3. M3 Segmented Auxiliary Card */}
        <div className="flex min-h-0 flex-1 flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
          <div className="mb-3 grid grid-cols-3 rounded-full bg-[var(--md-surface-container)] p-1 text-xs font-medium">
            <button
              onClick={() => setAuxTab('fan_param')}
              className={`inline-flex items-center justify-center gap-1 rounded-full py-1.5 transition ${
                auxTab === 'fan_param'
                  ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                  : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
              }`}
            >
              <Fan className="h-3.5 w-3.5" />
              风扇/标定
            </button>
            <button
              onClick={() => setAuxTab('dac')}
              className={`inline-flex items-center justify-center gap-1 rounded-full py-1.5 transition ${
                auxTab === 'dac'
                  ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                  : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
              }`}
            >
              <Sliders className="h-3.5 w-3.5" />
              底层 DAC
            </button>
            <button
              onClick={() => setAuxTab('diag')}
              className={`inline-flex items-center justify-center gap-1 rounded-full py-1.5 transition ${
                auxTab === 'diag'
                  ? 'bg-[var(--md-primary-container)] font-semibold text-[var(--md-on-primary-container)]'
                  : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
              }`}
            >
              <Cpu className="h-3.5 w-3.5" />
              通信/MTU
            </button>
          </div>

          <div className="min-h-0 flex-1 overflow-y-auto">
            {auxTab === 'fan_param' && (
              <div className="space-y-3">
                <div>
                  <div className="mb-1.5 flex items-center justify-between text-xs">
                    <span className="text-[var(--md-text-muted)]">风扇占空比 (25 kHz PWM)</span>
                    <span className="font-mono-num font-bold text-[var(--md-primary)]">
                      {fanDuty}%
                    </span>
                  </div>
                  <div className="mb-2 py-1">
                    <input
                      type="range"
                      min={0}
                      max={100}
                      value={fanDuty}
                      onChange={(e) => setFanDuty(Number(e.target.value))}
                      className="m3-slider w-full"
                      style={
                        {
                          '--slider-color': 'var(--md-primary)',
                          background: m3TrackBg(fanDuty, 0, 100, 'var(--md-primary)'),
                        } as React.CSSProperties
                      }
                    />
                  </div>
                  <div className="grid grid-cols-2 gap-2">
                    <button
                      onClick={() => exec(() => api.setFan(false, 0))}
                      className="rounded-full bg-[var(--md-surface-container)] py-1.5 text-xs font-medium text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)]"
                    >
                      自动温控
                    </button>
                    <button
                      onClick={() => exec(() => api.setFan(true, fanDuty))}
                      className="rounded-full bg-[var(--md-primary-container)] py-1.5 text-xs font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90"
                    >
                      设手动 {fanDuty}%
                    </button>
                  </div>
                </div>

                <div>
                  <div className="mb-1.5 text-xs text-[var(--md-text-muted)]">在线参数标定</div>
                  <select
                    value={selectedParamId}
                    onChange={(e) => {
                      const pid = Number(e.target.value);
                      setSelectedParamId(pid);
                      const def = params.find((p) => p.id === pid);
                      const cached = paramValues[String(pid)];
                      setParamValStr(String(cached ?? def?.default ?? 0));
                    }}
                    className="mb-2 w-full rounded-full bg-[var(--md-surface-container)] px-3 py-1.5 text-xs font-medium text-[var(--md-text)] outline-none"
                  >
                    {params.map((p) => (
                      <option key={p.id} value={p.id} className="bg-[var(--md-surface)]">
                        [0x{p.id.toString(16).padStart(2, '0').toUpperCase()}] {p.name}
                      </option>
                    ))}
                  </select>
                  <div className="flex items-center gap-1.5">
                    <input
                      value={paramValStr}
                      onChange={(e) => setParamValStr(e.target.value)}
                      className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num text-xs font-semibold outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                    />
                    <button
                      onClick={() => exec(() => api.paramGet(selectedParamId))}
                      className="h-8 rounded-full bg-[var(--md-surface-container)] px-3 text-xs font-medium hover:bg-[var(--md-surface-container-high)]"
                    >
                      读取
                    </button>
                    <button
                      onClick={() => {
                        const v = parseInt(paramValStr, 10);
                        if (Number.isNaN(v)) return notify('请输入整数参数值', 'err');
                        exec(() => api.paramSet(selectedParamId, v));
                      }}
                      className="h-8 rounded-full bg-[var(--md-primary)] px-3.5 text-xs font-semibold text-[var(--md-on-primary)] hover:opacity-90"
                    >
                      写入
                    </button>
                  </div>
                </div>
              </div>
            )}

            {auxTab === 'dac' && (
              <DacControlPanel
                actualCv={telemetry.dac_cv}
                actualCc={telemetry.dac_cc}
                dark={dark}
                notify={notify}
                onOpenCalib={onOpenCalib}
              />
            )}

            {auxTab === 'diag' && (
              <div className="space-y-3 pt-0.5">
                <div>
                  <p className="mb-1.5 text-xs text-[var(--md-text-muted)]">
                    自动遥测推送周期（CMD 0x07）：
                  </p>
                  <div className="grid grid-cols-4 gap-1.5">
                    {[
                      [100, '100ms'],
                      [250, '250ms'],
                      [500, '500ms'],
                      [0, '停止'],
                    ].map(([ms, label]) => (
                      <button
                        key={String(ms)}
                        type="button"
                        onClick={() => exec(() => api.setStream(Number(ms)))}
                        className="cursor-pointer rounded-full bg-[var(--md-surface-container)] py-1.5 text-xs font-medium text-[var(--md-text)] transition hover:bg-[var(--md-primary-container)] hover:text-[var(--md-on-primary-container)]"
                      >
                        {label}
                      </button>
                    ))}
                  </div>
                </div>

                {/* BLE MTU 读取与协商 */}
                <div className="rounded-[16px] bg-[var(--md-surface-container)]/60 p-2.5">
                  <div className="mb-2 flex items-center justify-between">
                    <span className="text-xs font-semibold text-[var(--md-text)]">BLE MTU 管理</span>
                    <button
                      type="button"
                      onClick={() =>
                        exec(async () => {
                          const res = await api.getBleMtu();
                          setMtuInput(String(res.ble_mtu));
                          notify(
                            `设备 MTU=${res.ble_mtu}B，最大载荷=${res.ble_max_payload}B`,
                            'ok'
                          );
                        })
                      }
                      className="cursor-pointer rounded-full bg-[var(--md-surface)] px-2.5 py-0.5 text-[11px] font-medium text-[var(--md-text)] shadow-xs transition hover:bg-[var(--md-primary-container)] hover:text-[var(--md-on-primary-container)]"
                    >
                      读取 MTU
                    </button>
                  </div>

                  <div className="mb-2 grid grid-cols-3 gap-1.5 text-center font-mono-num">
                    <div className="rounded-[10px] bg-[var(--md-surface)] px-1.5 py-1">
                      <div className="text-[10px] text-[var(--md-text-muted)]">设备 ATT_MTU</div>
                      <div className="text-xs font-bold text-[var(--md-text)]">
                        {status.connected && status.mode === 'ble' && status.ble_mtu
                          ? `${status.ble_mtu} B`
                          : '--'}
                      </div>
                    </div>
                    <div className="rounded-[10px] bg-[var(--md-surface)] px-1.5 py-1">
                      <div className="text-[10px] text-[var(--md-text-muted)]">最大载荷</div>
                      <div className="text-xs font-bold text-emerald-700 dark:text-emerald-400">
                        {status.connected && status.mode === 'ble' && status.ble_max_payload
                          ? `${status.ble_max_payload} B`
                          : '--'}
                      </div>
                    </div>
                    <div className="rounded-[10px] bg-[var(--md-surface)] px-1.5 py-1">
                      <div className="text-[10px] text-[var(--md-text-muted)]">发送分片</div>
                      <div className="text-xs font-bold text-[var(--md-primary)]">
                        {status.connected && status.mode === 'ble' && status.ble_tx_chunk
                          ? `${status.ble_tx_chunk} B`
                          : '--'}
                      </div>
                    </div>
                  </div>

                  <div className="mb-2 grid grid-cols-2 gap-1.5">
                    <button
                      type="button"
                      onClick={() => {
                        setMtuInput('23');
                        exec(async () => {
                          const res = await api.negotiateBleMtu(23);
                          notify(`已切换兼容模式：发送分片 ${res.ble_tx_chunk}B`, 'ok');
                        });
                      }}
                      className="cursor-pointer rounded-full bg-[var(--md-surface)] py-1 text-[11px] font-medium text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)]"
                    >
                      23B (20B 兼容)
                    </button>
                    <button
                      type="button"
                      onClick={() =>
                        exec(async () => {
                          const res = await api.negotiateBleMtu(undefined);
                          setMtuInput(String(res.ble_mtu));
                          notify(
                            `已启用最大 MTU=${res.ble_mtu}B (分片 ${res.ble_tx_chunk}B)`,
                            'ok'
                          );
                        })
                      }
                      className="cursor-pointer rounded-full bg-[var(--md-primary-container)] py-1 text-[11px] font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90"
                    >
                      自动协商最大
                    </button>
                  </div>

                  <form
                    onSubmit={(e) => {
                      e.preventDefault();
                      const v = parseInt(mtuInput, 10);
                      if (Number.isNaN(v) || v < 23 || v > 517) {
                        return notify('请输入 23 ~ 517 之间的 ATT_MTU', 'err');
                      }
                      exec(async () => {
                        const res = await api.negotiateBleMtu(v);
                        notify(
                          res.clamped
                            ? `设备上限 ${res.ble_mtu}B，已按 ${res.ble_tx_chunk}B 分片`
                            : `MTU=${res.ble_mtu}B，发送分片=${res.ble_tx_chunk}B`,
                          'ok'
                        );
                      });
                    }}
                    className="flex items-center gap-1.5"
                  >
                    <input
                      type="text"
                      inputMode="numeric"
                      value={mtuInput}
                      onChange={(e) => setMtuInput(e.target.value)}
                      placeholder="23~517"
                      className="h-7 min-w-0 flex-1 rounded-full bg-[var(--md-surface)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                    />
                    <button
                      type="submit"
                      className="h-7 shrink-0 cursor-pointer rounded-full bg-[var(--md-primary)] px-3 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90"
                    >
                      协商/应用
                    </button>
                  </form>
                </div>
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
