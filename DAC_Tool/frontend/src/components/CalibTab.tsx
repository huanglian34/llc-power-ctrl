import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertTriangle,
  CheckCircle2,
  Cpu,
  Minus,
  Plus,
  Power,
  RefreshCw,
  RotateCcw,
  Save,
  Send,
  Sliders,
  Zap,
} from 'lucide-react';
import { api } from '../api';
import { SweepTestPanel } from './SweepTestPanel';
import type { AdcRaw, ConnectionStatus, DeviceInfo, SweepState, Telemetry } from '../types';

interface CalibTabProps {
  status: ConnectionStatus;
  telemetry: Telemetry;
  adcRaw: AdcRaw;
  deviceInfo: DeviceInfo;
  paramValues: Record<string, number>;
  sweepState: SweepState;
  dark: boolean;
  notify: (msg: string, type?: 'ok' | 'err') => void;
}

interface ChannelDraft {
  setLowStr: string;
  measLowStr: string;
  setHighStr: string;
  measHighStr: string;
  activePoint: 'low' | 'high' | null;
  rawResetDone: boolean;
  savedOnce: boolean;
}

const createDefaultDraft = (): ChannelDraft => ({
  setLowStr: '0.2500',
  measLowStr: '',
  setHighStr: '2.2500',
  measHighStr: '',
  activePoint: null,
  rawResetDone: false,
  savedOnce: false,
});

const PARAM_ISENSE = 0x04;
const PARAM_VDDA = 0x05;
const PARAM_DAC_CV_GAIN = 0x06;
const PARAM_DAC_CV_OFFSET = 0x07;
const PARAM_DAC_CC_GAIN = 0x08;
const PARAM_DAC_CC_OFFSET = 0x09;

const SYS_ACT_CAL_ZERO = 0x02;
const SYS_ACT_GET_INFO = 0x03;
const SYS_ACT_SAVE_CALIB = 0x05;
const SYS_ACT_RESET_CALIB = 0x06;

const VERIFY_POINTS = [0.25, 0.5, 1.0, 1.25, 1.5, 2.0, 2.25];

const CALIB_PARAM_ROWS = [
  { id: PARAM_ISENSE, label: '电流灵敏度', unit: 'mV/A', def: 100, min: 20, max: 500 },
  { id: PARAM_DAC_CV_GAIN, label: 'DAC_CV 增益', unit: 'x10000', def: 10106, min: 8500, max: 11500 },
  { id: PARAM_DAC_CV_OFFSET, label: 'DAC_CV 零偏', unit: '0.1mV', def: -16, min: -2000, max: 2000 },
  { id: PARAM_DAC_CC_GAIN, label: 'DAC_CC 增益', unit: 'x10000', def: 10106, min: 8500, max: 11500 },
  { id: PARAM_DAC_CC_OFFSET, label: 'DAC_CC 零偏', unit: '0.1mV', def: -16, min: -2000, max: 2000 },
] as const;

export function CalibTab({
  status,
  telemetry,
  adcRaw,
  deviceInfo,
  paramValues,
  sweepState,
  dark,
  notify,
}: CalibTabProps) {
  const [subTab, setSubTab] = useState<'calib' | 'sweep'>('calib');
  const [ch, setCh] = useState<'cv' | 'cc'>('cv');
  const [drafts, setDrafts] = useState<Record<'cv' | 'cc', ChannelDraft>>({
    cv: createDefaultDraft(),
    cc: createDefaultDraft(),
  });
  const [busy, setBusy] = useState(false);

  // Current calibration input
  const [isenseStr, setIsenseStr] = useState(String(paramValues[String(PARAM_ISENSE)] ?? 100));

  // Manual param table edits
  const [manualEdits, setManualEdits] = useState<Record<number, string>>({});

  // Verification readout (full 0 ~ 2.5V range)
  const [verifyNum, setVerifyNum] = useState<number>(1.25);
  const [verifyStr, setVerifyStr] = useState<string>('1.2500');
  const [verifyTarget, setVerifyTarget] = useState<number | null>(null);
  const [verifyMeasStr, setVerifyMeasStr] = useState('');

  const isStandby = telemetry.state_code === 0;
  const vddaMv = paramValues[String(PARAM_VDDA)] ?? 3300;
  const adcCvMv = adcRaw.dac_cv !== null ? Math.round((adcRaw.dac_cv * vddaMv) / 4095) : null;
  const adcCcMv = adcRaw.dac_cc !== null ? Math.round((adcRaw.dac_cc * vddaMv) / 4095) : null;
  const curAdcMv = ch === 'cv' ? adcCvMv : adcCcMv;
  const curActualDac = ch === 'cv' ? telemetry.dac_cv : telemetry.dac_cc;

  const gainId = ch === 'cv' ? PARAM_DAC_CV_GAIN : PARAM_DAC_CC_GAIN;
  const offId = ch === 'cv' ? PARAM_DAC_CV_OFFSET : PARAM_DAC_CC_OFFSET;
  const curGain = paramValues[String(gainId)] ?? 10000;
  const curOffset = paramValues[String(offId)] ?? 0;

  const cur = drafts[ch];
  const updateCur = (patch: Partial<ChannelDraft>) => {
    setDrafts((prev) => ({
      ...prev,
      [ch]: { ...prev[ch], ...patch },
    }));
  };

  useEffect(() => {
    const v = paramValues[String(PARAM_ISENSE)];
    if (v !== undefined) setIsenseStr(String(v));
  }, [paramValues]);

  const refreshAllParams = useCallback(
    async (silent = false) => {
      if (!status.connected) return;
      setBusy(true);
      try {
        await api.paramGet(PARAM_VDDA);
        await new Promise((r) => setTimeout(r, 45));
        for (const row of CALIB_PARAM_ROWS) {
          await api.paramGet(row.id);
          await new Promise((r) => setTimeout(r, 45));
        }
        await api.sysAction(SYS_ACT_GET_INFO);
        setManualEdits({});
        if (!silent) notify('已从下位机同步全部校准参数', 'ok');
      } catch (e) {
        if (!silent) notify(e instanceof Error ? e.message : String(e), 'err');
      } finally {
        setBusy(false);
      }
    },
    [status.connected, notify]
  );

  // Sync params once when entering the Calibration tab while connected
  useEffect(() => {
    if (status.connected) {
      void refreshAllParams(true);
    }
  }, [status.connected, refreshAllParams]);

  const calc = useMemo(() => {
    const s1 = parseFloat(cur.setLowStr);
    const m1 = parseFloat(cur.measLowStr);
    const s2 = parseFloat(cur.setHighStr);
    const m2 = parseFloat(cur.measHighStr);
    if (
      Number.isNaN(s1) ||
      Number.isNaN(m1) ||
      Number.isNaN(s2) ||
      Number.isNaN(m2) ||
      s1 < 0 ||
      s2 > 2.5 ||
      s2 - s1 < 0.2 ||
      m2 - m1 < 0.2
    ) {
      return null;
    }

    const set1 = s1 * 10000;
    const set2 = s2 * 10000;
    const meas1 = m1 * 10000;
    const meas2 = m2 * 10000;

    const hwSlope = (meas2 - meas1) / (set2 - set1);
    const hwErrPct = (hwSlope - 1) * 100;
    const hwOffsetMv = (meas1 - hwSlope * set1) / 10;

    const gainX10000 = Math.round(((set2 - set1) / (meas2 - meas1)) * 10000);
    const offset01Mv = Math.round(set1 - (gainX10000 / 10000) * meas1);
    const valid =
      gainX10000 >= 8500 &&
      gainX10000 <= 11500 &&
      offset01Mv >= -2000 &&
      offset01Mv <= 2000;

    return { hwErrPct, hwOffsetMv, gainX10000, offset01Mv, valid };
  }, [cur.setLowStr, cur.measLowStr, cur.setHighStr, cur.measHighStr]);

  const outputRawPoint = async (which: 'low' | 'high') => {
    if (!status.connected) return notify('请先连接设备', 'err');
    if (!isStandby) return notify('请先点击「关闭输出 OFF」进入待机态再校准', 'err');
    const v = parseFloat(which === 'low' ? cur.setLowStr : cur.setHighStr);
    if (Number.isNaN(v) || v < 0 || v > 2.5) {
      return notify('设定值必须在 0 ~ 2.5 V 之间', 'err');
    }
    setBusy(true);
    try {
      if (!cur.rawResetDone) {
        await api.paramSet(gainId, 10000);
        await api.paramSet(offId, 0);
      }
      if (ch === 'cv') await api.setDac(v, undefined);
      else await api.setDac(undefined, v);
      updateCur({ rawResetDone: true, activePoint: which, savedOnce: false });
      notify(`已输出 ${v.toFixed(4)} V（原始未校准态），请用万用表测量并填入右侧`, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const applyDacCalib = async (saveToFlash: boolean) => {
    if (!status.connected) return notify('请先连接设备', 'err');
    if (saveToFlash && !isStandby) {
      return notify('写入 Flash 必须在 STANDBY 待机态执行，请先关闭主输出', 'err');
    }
    if (!calc || !calc.valid) {
      return notify('计算系数超出安全范围 (Gain 0.85~1.15, Offset ±200mV)', 'err');
    }
    setBusy(true);
    try {
      await api.paramSet(gainId, calc.gainX10000);
      await api.paramSet(offId, calc.offset01Mv);
      if (saveToFlash) {
        await api.sysAction(SYS_ACT_SAVE_CALIB);
      }
      await api.paramGet(gainId);
      await new Promise((r) => setTimeout(r, 55));
      await api.paramGet(offId);
      updateCur({ savedOnce: saveToFlash, rawResetDone: false });
      notify(
        saveToFlash
          ? `DAC_${ch.toUpperCase()} 校准已写入并保存到 Flash (G=${(calc.gainX10000 / 10000).toFixed(4)}, O=${(calc.offset01Mv / 10).toFixed(1)}mV)`
          : `DAC_${ch.toUpperCase()} 校准已写入 RAM 生效（未存 Flash），可先在下方抽检`,
        'ok'
      );
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const saveAllToFlash = async () => {
    if (!status.connected) return notify('请先连接设备', 'err');
    if (!isStandby) return notify('请先关闭主输出进入 STANDBY 待机态再存 Flash', 'err');
    setBusy(true);
    try {
      await api.sysAction(SYS_ACT_SAVE_CALIB);
      notify('全部 DAC/ADC 校准参数已保存到 STM32 Flash（掉电不丢）', 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const resetDacDefaults = async () => {
    if (!status.connected) return notify('请先连接设备', 'err');
    if (!isStandby) return notify('请先关闭主输出进入 STANDBY 待机态再恢复默认', 'err');
    setBusy(true);
    try {
      await api.sysAction(SYS_ACT_RESET_CALIB);
      setDrafts({ cv: createDefaultDraft(), cc: createDefaultDraft() });
      await refreshAllParams(true);
      notify('已恢复 DAC 出厂默认校准 (G=1.0000, O=0) 并写入 Flash', 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const outputVerifyPoint = async (v: number) => {
    if (!status.connected) return notify('请先连接设备', 'err');
    const clamped = Math.max(0, Math.min(2.5, Math.round(v * 10000) / 10000));
    setVerifyNum(clamped);
    setVerifyStr(clamped.toFixed(4));
    setBusy(true);
    try {
      if (ch === 'cv') await api.setDac(clamped, undefined);
      else await api.setDac(undefined, clamped);
      setVerifyTarget(clamped);
      setVerifyMeasStr('');
      notify(`已输出抽检点 DAC_${ch.toUpperCase()} = ${clamped.toFixed(4)} V`, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const stepVerify = (delta: number) => {
    const base = parseFloat(verifyStr);
    const next = Math.max(0, Math.min(2.5, Math.round(((Number.isNaN(base) ? verifyNum : base) + delta) * 10000) / 10000));
    setVerifyNum(next);
    setVerifyStr(next.toFixed(4));
  };

  const applySingleParam = async (id: number, raw: string, min: number, max: number, label: string) => {
    if (!status.connected) return notify('请先连接设备', 'err');
    const v = parseInt(raw, 10);
    if (Number.isNaN(v) || v < min || v > max) {
      return notify(`${label} 需在 ${min} ~ ${max} 之间`, 'err');
    }
    setBusy(true);
    try {
      await api.paramSet(id, v);
      await api.paramGet(id);
      notify(`已写入 ${label} = ${v}（如需掉电保存请点「全部存 Flash」）`, 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const calibrateCurrentZero = async () => {
    if (!status.connected) return notify('请先连接设备', 'err');
    setBusy(true);
    try {
      await api.sysAction(SYS_ACT_CAL_ZERO);
      await new Promise((r) => setTimeout(r, 60));
      await api.sysAction(SYS_ACT_GET_INFO);
      notify('空载电流校零完成', 'ok');
    } catch (e) {
      notify(e instanceof Error ? e.message : String(e), 'err');
    } finally {
      setBusy(false);
    }
  };

  const verifyRefV = verifyTarget ?? curActualDac;
  const verifyErrMv = useMemo(() => {
    if (verifyRefV === null) return null;
    const m = parseFloat(verifyMeasStr);
    if (Number.isNaN(m)) return null;
    return (m - verifyRefV) * 1000;
  }, [verifyRefV, verifyMeasStr]);

  const verifyAccent = ch === 'cv' ? '#0F9D58' : '#1A73E8';
  const verifyPct = Math.max(0, Math.min(100, (verifyNum / 2.5) * 100));

  return (
    <div className="flex h-full min-h-0 flex-col gap-3.5">
      {/* ================= TOP BAR: Mode Switch + Safety Status + Live Readbacks + Global Flash Actions ================= */}
      <div className="flex shrink-0 flex-wrap items-center justify-between gap-3 rounded-[22px] bg-[var(--md-surface)] px-4 py-3 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
        <div className="flex flex-wrap items-center gap-3">
          <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
            {(
              [
                ['calib', '两点校准'],
                ['sweep', '自动扫点测试'],
              ] as const
            ).map(([k, label]) => (
              <button
                key={k}
                type="button"
                onClick={() => setSubTab(k)}
                className={`cursor-pointer rounded-full px-3.5 py-1 font-semibold transition ${
                  subTab === k
                    ? 'bg-[var(--md-primary)] text-[var(--md-on-primary)]'
                    : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                }`}
              >
                {label}
              </button>
            ))}
          </div>

          <div className="flex items-center gap-2">
            <span
              className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-semibold ${
                isStandby
                  ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300'
                  : 'bg-amber-500/20 text-amber-700 dark:text-amber-300'
              }`}
            >
              <span
                className={`h-2 w-2 rounded-full ${isStandby ? 'bg-emerald-500' : 'bg-amber-500'}`}
              />
              {telemetry.state}
            </span>
            {!isStandby && (
              <button
                type="button"
                onClick={() => void api.setPower(false).catch((e) => notify(String(e), 'err'))}
                className="inline-flex cursor-pointer items-center gap-1 rounded-full bg-rose-600 px-3 py-1 text-xs font-semibold text-white transition hover:bg-rose-500"
              >
                <Power className="h-3.5 w-3.5" />
                先关闭输出 OFF
              </button>
            )}
          </div>

          <div className="hidden h-5 w-px bg-[var(--md-outline)] md:block" />

          <div className="flex flex-wrap items-center gap-3 font-mono-num text-xs">
            <span className="text-[var(--md-text-muted)]">
              CV 设定/回采:{' '}
              <strong className="text-emerald-700 dark:text-emerald-400">
                {telemetry.dac_cv !== null ? telemetry.dac_cv.toFixed(4) : '-.----'}V
              </strong>{' '}
              / <strong className="text-[var(--md-text)]">{adcCvMv ?? '--'} mV</strong>
            </span>
            <span className="text-[var(--md-text-muted)]">
              CC 设定/回采:{' '}
              <strong className="text-blue-700 dark:text-blue-400">
                {telemetry.dac_cc !== null ? telemetry.dac_cc.toFixed(4) : '-.----'}V
              </strong>{' '}
              / <strong className="text-[var(--md-text)]">{adcCcMv ?? '--'} mV</strong>
            </span>
            <span className="text-[var(--md-text-muted)]">
              I0 零偏: <strong className="text-[var(--md-text)]">{deviceInfo.izero}</strong>
            </span>
          </div>
        </div>

        <div className="flex items-center gap-2">
          <button
            type="button"
            disabled={busy || !status.connected}
            onClick={() => void refreshAllParams(false)}
            className="inline-flex h-8 cursor-pointer items-center gap-1.5 rounded-full bg-[var(--md-surface-container)] px-3 text-xs font-medium text-[var(--md-text)] transition hover:bg-[var(--md-surface-container-high)] disabled:opacity-45"
          >
            <RefreshCw className={`h-3.5 w-3.5 ${busy ? 'animate-spin' : ''}`} />
            读取全部
          </button>
          <button
            type="button"
            disabled={busy || !status.connected || !isStandby}
            onClick={() => void resetDacDefaults()}
            className="inline-flex h-8 cursor-pointer items-center gap-1.5 rounded-full bg-[var(--md-surface-container)] px-3 text-xs font-medium text-[var(--md-text-muted)] transition hover:bg-rose-500/15 hover:text-rose-600 disabled:opacity-45"
          >
            <RotateCcw className="h-3.5 w-3.5" />
            恢复默认
          </button>
          <button
            type="button"
            disabled={busy || !status.connected || !isStandby}
            onClick={() => void saveAllToFlash()}
            className="inline-flex h-8 cursor-pointer items-center gap-1.5 rounded-full bg-[var(--md-primary)] px-3.5 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 disabled:opacity-45"
          >
            <Save className="h-3.5 w-3.5" />
            全部存 Flash
          </button>
        </div>
      </div>

      {/* ================= MAIN WORKSPACE ================= */}
      {subTab === 'sweep' ? (
        <SweepTestPanel
          status={status}
          isStandby={isStandby}
          sweepState={sweepState}
          paramValues={paramValues}
          dark={dark}
          notify={notify}
        />
      ) : (
      <div className="grid min-h-0 flex-1 grid-cols-12 gap-3.5">
        {/* LEFT (7 cols): DAC Two-Point Linear Calibration + Multi-Point Verification */}
        <div className="col-span-12 flex min-h-0 flex-col gap-3.5 overflow-y-auto lg:col-span-7">
          {/* Card 1: Two-Point Calibration Workbench */}
          <div className="rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
            <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
              <div className="flex items-center gap-2">
                <span className="flex h-8 w-8 items-center justify-center rounded-full bg-[var(--md-primary-container)] text-[var(--md-on-primary-container)]">
                  <Sliders className="h-4 w-4" />
                </span>
                <div>
                  <h2 className="text-sm font-bold text-[var(--md-text)]">DAC 两点线性校准</h2>
                  <p className="text-[11px] text-[var(--md-text-muted)]">
                    输出设定值 → 填入万用表实测值 → 自动计算增益/零偏并写入 Flash
                  </p>
                </div>
              </div>

              <div className="inline-flex rounded-full bg-[var(--md-surface-container)] p-0.5 text-xs">
                {(
                  [
                    ['cv', 'DAC_CV (PA8 / 电压)'],
                    ['cc', 'DAC_CC (PA9 / 限流)'],
                  ] as const
                ).map(([k, title]) => (
                  <button
                    key={k}
                    type="button"
                    onClick={() => setCh(k)}
                    className={`cursor-pointer rounded-full px-3.5 py-1 font-semibold transition ${
                      ch === k
                        ? 'bg-[var(--md-primary)] text-[var(--md-on-primary)]'
                        : 'text-[var(--md-text-muted)] hover:text-[var(--md-text)]'
                    }`}
                  >
                    {title}
                  </button>
                ))}
              </div>
            </div>

            {/* Current MCU Calibration Status Banner */}
            <div className="mb-3 flex flex-wrap items-center justify-between gap-2 rounded-[14px] bg-[var(--md-surface-container)] px-3.5 py-2 text-xs">
              <span className="text-[var(--md-text-muted)]">
                下位机当前 <strong className="text-[var(--md-text)]">DAC_{ch.toUpperCase()}</strong> 生效系数：
              </span>
              <span className="font-mono-num font-bold text-[var(--md-text)]">
                Gain = {(curGain / 10000).toFixed(4)} ({curGain}) &nbsp;·&nbsp; Offset ={' '}
                {curOffset >= 0 ? '+' : ''}
                {(curOffset / 10).toFixed(1)} mV ({curOffset})
              </span>
            </div>

            {!isStandby && (
              <div className="mb-3 flex items-center gap-2 rounded-[14px] bg-amber-500/15 px-3 py-2 text-xs font-medium text-amber-700 dark:text-amber-300">
                <AlertTriangle className="h-4 w-4 shrink-0" />
                <span>当前处于非待机状态，请先关闭 LLC 主输出（STANDBY）后再执行校准和写 Flash。</span>
              </div>
            )}

            {/* Two-Point Table */}
            <div className="mb-3 overflow-hidden rounded-[16px] border border-[var(--md-outline)]">
              <div className="grid grid-cols-12 bg-[var(--md-surface-container)] px-3 py-2 text-[11px] font-semibold text-[var(--md-text-muted)]">
                <div className="col-span-2">校准点</div>
                <div className="col-span-3">设定值 (V)</div>
                <div className="col-span-2 text-center">原始输出</div>
                <div className="col-span-5">万用表实测值 (V)</div>
              </div>

              {(
                [
                  ['low', '第 1 点', '低点 (推荐 0.25V)', cur.setLowStr, cur.measLowStr],
                  ['high', '第 2 点', '高点 (推荐 2.25V)', cur.setHighStr, cur.measHighStr],
                ] as const
              ).map(([which, title, sub, setVal, measVal]) => (
                <div
                  key={which}
                  className={`grid grid-cols-12 items-center gap-2 border-t border-[var(--md-outline)] px-3 py-2.5 ${
                    cur.activePoint === which ? 'bg-emerald-500/8' : ''
                  }`}
                >
                  <div className="col-span-2">
                    <div className="text-xs font-semibold text-[var(--md-text)]">{title}</div>
                    <div className="text-[10px] text-[var(--md-text-muted)]">{sub}</div>
                  </div>
                  <div className="col-span-3">
                    <input
                      type="text"
                      inputMode="decimal"
                      value={setVal}
                      onChange={(e) =>
                        updateCur(
                          which === 'low'
                            ? { setLowStr: e.target.value }
                            : { setHighStr: e.target.value }
                        )
                      }
                      className="h-8 w-full rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                    />
                  </div>
                  <div className="col-span-2 flex justify-center">
                    <button
                      type="button"
                      disabled={busy || !status.connected || !isStandby}
                      onClick={() => void outputRawPoint(which)}
                      className="inline-flex h-8 cursor-pointer items-center gap-1 rounded-full bg-[var(--md-primary-container)] px-3 text-xs font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90 disabled:opacity-45"
                    >
                      <Send className="h-3 w-3" />
                      输出
                    </button>
                  </div>
                  <div className="col-span-5 flex items-center gap-1.5">
                    <input
                      type="text"
                      inputMode="decimal"
                      value={measVal}
                      onChange={(e) =>
                        updateCur(
                          which === 'low'
                            ? { measLowStr: e.target.value }
                            : { measHighStr: e.target.value }
                        )
                      }
                      placeholder="输入万用表实测电压"
                      className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface-container)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                    />
                    <button
                      type="button"
                      disabled={curAdcMv === null}
                      onClick={() =>
                        curAdcMv !== null &&
                        updateCur(
                          which === 'low'
                            ? { measLowStr: (curAdcMv / 1000).toFixed(4) }
                            : { measHighStr: (curAdcMv / 1000).toFixed(4) }
                        )
                      }
                      className="h-8 shrink-0 cursor-pointer rounded-full bg-[var(--md-surface-container)] px-2.5 text-[11px] font-medium text-[var(--md-text-muted)] hover:bg-[var(--md-surface-container-high)] hover:text-[var(--md-text)] disabled:opacity-40"
                      title={
                        curAdcMv !== null
                          ? `填入当前 ADC 回采值 (${(curAdcMv / 1000).toFixed(3)}V)`
                          : '无 ADC 回采数据'
                      }
                    >
                      填回采
                    </button>
                  </div>
                </div>
              ))}
            </div>

            {/* Result Preview & Apply Buttons */}
            <div className="flex flex-wrap items-center justify-between gap-3 rounded-[16px] bg-[var(--md-surface-container)] px-3.5 py-2.5">
              <div className="text-xs">
                {calc ? (
                  <div className="space-y-0.5 font-mono-num">
                    <div>
                      <span className="text-[var(--md-text-muted)]">实测硬件偏差：</span>
                      <strong className="text-[var(--md-text)]">
                        {calc.hwErrPct >= 0 ? '+' : ''}
                        {calc.hwErrPct.toFixed(2)}%
                      </strong>
                      <span className="ml-2 text-[var(--md-text-muted)]">
                        (硬件零偏 {calc.hwOffsetMv >= 0 ? '+' : ''}
                        {calc.hwOffsetMv.toFixed(1)} mV)
                      </span>
                    </div>
                    <div
                      className={
                        calc.valid
                          ? 'font-bold text-emerald-700 dark:text-emerald-400'
                          : 'font-bold text-rose-600'
                      }
                    >
                      拟写入补偿: Gain = {(calc.gainX10000 / 10000).toFixed(4)} ({calc.gainX10000}) ·
                      Offset = {calc.offset01Mv >= 0 ? '+' : ''}
                      {(calc.offset01Mv / 10).toFixed(1)} mV
                    </div>
                  </div>
                ) : (
                  <span className="text-[var(--md-text-muted)]">
                    依次点第 1/2 点「输出」并填入万用表实测电压，自动计算线性补偿系数。
                  </span>
                )}
              </div>

              <div className="flex items-center gap-2">
                <button
                  type="button"
                  disabled={busy || !status.connected || !calc || !calc.valid}
                  onClick={() => void applyDacCalib(false)}
                  className="h-8 cursor-pointer rounded-full bg-[var(--md-surface)] px-3.5 text-xs font-semibold text-[var(--md-text)] shadow-xs transition hover:bg-[var(--md-surface-container-high)] disabled:opacity-45"
                >
                  仅写 RAM 试测
                </button>
                <button
                  type="button"
                  disabled={busy || !status.connected || !isStandby || !calc || !calc.valid}
                  onClick={() => void applyDacCalib(true)}
                  className="inline-flex h-8 cursor-pointer items-center gap-1.5 rounded-full bg-[var(--md-primary)] px-4 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 disabled:opacity-45"
                >
                  <Save className="h-3.5 w-3.5" />
                  写入并存 Flash
                </button>
              </div>
            </div>
          </div>

          {/* Card 2: Post-Calibration Full-Range Verification Bench */}
          <div className="rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
            <div className="mb-2.5 flex flex-wrap items-center justify-between gap-2">
              <div className="flex items-center gap-2">
                <CheckCircle2 className="h-4 w-4 text-emerald-600 dark:text-emerald-400" />
                <span className="text-sm font-bold text-[var(--md-text)]">
                  校准后全范围复测（DAC_{ch.toUpperCase()} · 0 ~ 2.5V）
                </span>
              </div>
              <div className="flex flex-wrap gap-1">
                {VERIFY_POINTS.map((v) => (
                  <button
                    key={v}
                    type="button"
                    disabled={busy || !status.connected}
                    onClick={() => void outputVerifyPoint(v)}
                    className={`cursor-pointer rounded-full px-2 py-0.5 font-mono-num text-[11px] font-semibold transition disabled:opacity-45 ${
                      verifyTarget !== null && Math.abs(verifyTarget - v) < 0.0005
                        ? 'bg-[var(--md-primary)] text-[var(--md-on-primary)]'
                        : 'bg-[var(--md-surface-container)] text-[var(--md-text-muted)] hover:bg-[var(--md-primary-container)] hover:text-[var(--md-on-primary-container)]'
                    }`}
                  >
                    {v.toFixed(2)}V
                  </button>
                ))}
              </div>
            </div>

            {/* Full-Range Slider (auto-send on release) + Numeric Input */}
            <div className="mb-3 space-y-2 rounded-[16px] bg-[var(--md-surface-container)]/55 p-3">
              <div className="py-0.5">
                <input
                  type="range"
                  min={0}
                  max={2.5}
                  step={0.005}
                  value={verifyNum}
                  onChange={(e) => {
                    const v = parseFloat(e.target.value);
                    if (!Number.isNaN(v)) {
                      setVerifyNum(v);
                      setVerifyStr(v.toFixed(4));
                    }
                  }}
                  onPointerUp={(e) => {
                    const v = parseFloat((e.target as HTMLInputElement).value);
                    if (!Number.isNaN(v) && status.connected) {
                      void outputVerifyPoint(v);
                    }
                  }}
                  className="m3-slider w-full"
                  style={
                    {
                      '--slider-color': verifyAccent,
                      background: `linear-gradient(to right, ${verifyAccent} 0%, ${verifyAccent} ${verifyPct}%, var(--md-surface-container-high) ${verifyPct}%, var(--md-surface-container-high) 100%)`,
                    } as React.CSSProperties
                  }
                />
              </div>

              <form
                onSubmit={(e) => {
                  e.preventDefault();
                  const v = parseFloat(verifyStr);
                  if (Number.isNaN(v) || v < 0 || v > 2.5) {
                    return notify('请输入 0 ~ 2.5 V 之间的复测电压', 'err');
                  }
                  void outputVerifyPoint(v);
                }}
                className="flex items-center gap-1.5"
              >
                <button
                  type="button"
                  onClick={() => stepVerify(-0.01)}
                  title="-0.01V"
                  className="flex h-8 w-8 shrink-0 cursor-pointer items-center justify-center rounded-full bg-[var(--md-surface)] text-[var(--md-text)] shadow-xs hover:bg-[var(--md-surface-container-high)]"
                >
                  <Minus className="h-3.5 w-3.5" />
                </button>
                <input
                  type="text"
                  inputMode="decimal"
                  value={verifyStr}
                  onChange={(e) => {
                    setVerifyStr(e.target.value);
                    const v = parseFloat(e.target.value);
                    if (!Number.isNaN(v)) setVerifyNum(Math.max(0, Math.min(2.5, v)));
                  }}
                  placeholder="0.0000 ~ 2.5000"
                  className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                />
                <span className="font-mono-num text-xs font-semibold text-[var(--md-text-muted)]">V</span>
                <button
                  type="button"
                  onClick={() => stepVerify(0.01)}
                  title="+0.01V"
                  className="flex h-8 w-8 shrink-0 cursor-pointer items-center justify-center rounded-full bg-[var(--md-surface)] text-[var(--md-text)] shadow-xs hover:bg-[var(--md-surface-container-high)]"
                >
                  <Plus className="h-3.5 w-3.5" />
                </button>
                <button
                  type="submit"
                  disabled={busy || !status.connected}
                  className="inline-flex h-8 shrink-0 cursor-pointer items-center gap-1 rounded-full bg-[var(--md-primary)] px-3.5 text-xs font-semibold text-[var(--md-on-primary)] transition hover:opacity-90 disabled:opacity-45"
                >
                  <Send className="h-3 w-3" />
                  输出复测
                </button>
              </form>
            </div>

            <div className="grid grid-cols-12 items-center gap-2 rounded-[14px] bg-[var(--md-surface-container)] px-3.5 py-2.5 text-xs">
              <div className="col-span-4 font-mono-num">
                <span className="text-[var(--md-text-muted)]">当前设定: </span>
                <strong className="text-[var(--md-text)]">
                  {curActualDac !== null ? `${curActualDac.toFixed(4)} V` : '--'}
                </strong>
              </div>
              <div className="col-span-3 font-mono-num">
                <span className="text-[var(--md-text-muted)]">ADC回采: </span>
                <strong className="text-[var(--md-text)]">
                  {curAdcMv !== null ? `${(curAdcMv / 1000).toFixed(3)} V` : '--'}
                </strong>
              </div>
              <div className="col-span-5 flex items-center gap-2">
                <input
                  type="text"
                  inputMode="decimal"
                  value={verifyMeasStr}
                  onChange={(e) => setVerifyMeasStr(e.target.value)}
                  placeholder="填万用表复测(V)"
                  className="h-7 min-w-0 flex-1 rounded-full bg-[var(--md-surface)] px-2.5 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                />
                <span
                  className={`shrink-0 font-mono-num font-bold ${
                    verifyErrMv === null
                      ? 'text-[var(--md-text-muted)]'
                      : Math.abs(verifyErrMv) <= 2.0
                        ? 'text-emerald-700 dark:text-emerald-400'
                        : 'text-amber-600 dark:text-amber-400'
                  }`}
                >
                  {verifyErrMv !== null
                    ? `${verifyErrMv >= 0 ? '+' : ''}${verifyErrMv.toFixed(1)} mV`
                    : '误差 --'}
                </span>
              </div>
            </div>
          </div>
        </div>

        {/* RIGHT (5 cols): ADC VDDA & Current Calibration + Full Parameter Table */}
        <div className="col-span-12 flex min-h-0 flex-col gap-3.5 overflow-y-auto lg:col-span-5">
          {/* Card 3: ADC VDDA & Current Sense Calibration */}
          <div className="rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
            <div className="mb-3 flex items-center gap-2">
              <span className="flex h-8 w-8 items-center justify-center rounded-full bg-emerald-500/15 text-emerald-700 dark:text-emerald-400">
                <Zap className="h-4 w-4" />
              </span>
              <div>
                <h2 className="text-sm font-bold text-[var(--md-text)]">ADC 基准与电流标定</h2>
                <p className="text-[11px] text-[var(--md-text-muted)]">
                  先标定 VDDA 可让所有 ADC 回采与电压/电流显示更准确
                </p>
              </div>
            </div>

            <div className="space-y-3">
              {/* VDDA (Auto-measured on boot via 1.2V VREFINT) */}
              <div className="flex items-center justify-between rounded-[14px] bg-[var(--md-surface-container)]/65 px-3 py-2.5 text-xs">
                <div>
                  <div className="font-semibold text-[var(--md-text)]">VDDA 自动反推基准 (1.2V VREFINT)</div>
                  <div className="text-[11px] text-[var(--md-text-muted)]">
                    每次上电自动采样内部基准计算，无需手动标定
                  </div>
                </div>
                <span className="rounded-full bg-emerald-500/15 px-3 py-1 font-mono-num text-xs font-bold text-emerald-700 dark:text-emerald-300">
                  {vddaMv} mV
                </span>
              </div>

              {/* ISENSE */}
              <div className="rounded-[14px] bg-[var(--md-surface-container)]/65 p-2.5">
                <div className="mb-1.5 flex items-center justify-between text-xs">
                  <span className="font-semibold text-[var(--md-text)]">电流采样灵敏度 (mV/A)</span>
                  <div className="flex items-center gap-1">
                    {[
                      [100, 'A1(100)'],
                      [250, 'A2(250)'],
                    ].map(([val, tag]) => (
                      <button
                        key={String(val)}
                        type="button"
                        onClick={() => setIsenseStr(String(val))}
                        className="cursor-pointer rounded-full bg-[var(--md-surface)] px-2 py-0.5 font-mono-num text-[10px] font-medium text-[var(--md-text-muted)] hover:bg-[var(--md-primary-container)] hover:text-[var(--md-on-primary-container)]"
                      >
                        {tag}
                      </button>
                    ))}
                  </div>
                </div>
                <div className="flex items-center gap-1.5">
                  <input
                    type="text"
                    inputMode="numeric"
                    value={isenseStr}
                    onChange={(e) => setIsenseStr(e.target.value)}
                    className="h-8 min-w-0 flex-1 rounded-full bg-[var(--md-surface)] px-3 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                  />
                  <button
                    type="button"
                    disabled={busy || !status.connected}
                    onClick={() =>
                      void applySingleParam(PARAM_ISENSE, isenseStr, 20, 500, '电流灵敏度')
                    }
                    className="h-8 shrink-0 cursor-pointer rounded-full bg-[var(--md-primary)] px-3.5 text-xs font-semibold text-[var(--md-on-primary)] hover:opacity-90 disabled:opacity-45"
                  >
                    写入
                  </button>
                </div>
              </div>

              {/* Current Zero Calibration */}
              <div className="flex items-center justify-between rounded-[14px] bg-[var(--md-surface-container)]/65 px-3 py-2.5 text-xs">
                <div>
                  <div className="font-semibold text-[var(--md-text)]">空载电流零偏校准</div>
                  <div className="font-mono-num text-[11px] text-[var(--md-text-muted)]">
                    CH2 原始: {adcRaw.iout ?? '----'} · 当前零偏 I0={deviceInfo.izero}
                  </div>
                </div>
                <button
                  type="button"
                  disabled={busy || !status.connected}
                  onClick={() => void calibrateCurrentZero()}
                  className="h-8 shrink-0 cursor-pointer rounded-full bg-[var(--md-primary-container)] px-3.5 text-xs font-semibold text-[var(--md-on-primary-container)] transition hover:opacity-90 disabled:opacity-45"
                >
                  空载校零
                </button>
              </div>
            </div>
          </div>

          {/* Card 4: Direct Calibration Parameter Table */}
          <div className="flex min-h-0 flex-1 flex-col rounded-[24px] bg-[var(--md-surface)] p-4 shadow-[0_1px_3px_rgba(0,0,0,0.06)]">
            <div className="mb-2.5 flex items-center justify-between">
              <div className="flex items-center gap-2">
                <Cpu className="h-4 w-4 text-[var(--md-primary)]" />
                <span className="text-sm font-bold text-[var(--md-text)]">校准参数明细 (0x04~0x09)</span>
              </div>
              <span className="text-[11px] text-[var(--md-text-muted)]">支持单项直接微调</span>
            </div>

            <div className="space-y-1.5 overflow-y-auto">
              {CALIB_PARAM_ROWS.map((row) => {
                const liveVal = paramValues[String(row.id)] ?? row.def;
                const editVal = manualEdits[row.id] ?? String(liveVal);
                return (
                  <div
                    key={row.id}
                    className="flex items-center justify-between gap-2 rounded-[12px] bg-[var(--md-surface-container)]/55 px-2.5 py-1.5 text-xs"
                  >
                    <div className="min-w-0 flex-1">
                      <div className="truncate font-medium text-[var(--md-text)]">
                        <span className="mr-1 font-mono-num text-[10px] text-[var(--md-text-muted)]">
                          0x{row.id.toString(16).padStart(2, '0').toUpperCase()}
                        </span>
                        {row.label}
                      </div>
                    </div>
                    <input
                      type="text"
                      inputMode="numeric"
                      value={editVal}
                      onChange={(e) =>
                        setManualEdits((prev) => ({ ...prev, [row.id]: e.target.value }))
                      }
                      className="h-7 w-22 rounded-full bg-[var(--md-surface)] px-2.5 text-right font-mono-num text-xs font-semibold text-[var(--md-text)] outline-none focus:ring-2 focus:ring-[var(--md-primary)]"
                    />
                    <span className="w-11 shrink-0 font-mono-num text-[10px] text-[var(--md-text-muted)]">
                      {row.unit}
                    </span>
                    <button
                      type="button"
                      disabled={busy || !status.connected}
                      onClick={() =>
                        void applySingleParam(row.id, editVal, row.min, row.max, row.label)
                      }
                      className="h-7 shrink-0 cursor-pointer rounded-full bg-[var(--md-surface)] px-2.5 text-[11px] font-semibold text-[var(--md-primary)] shadow-xs hover:bg-[var(--md-primary-container)] disabled:opacity-45"
                    >
                      写入
                    </button>
                  </div>
                );
              })}
            </div>
          </div>
        </div>
      </div>
      )}
    </div>
  );
}
